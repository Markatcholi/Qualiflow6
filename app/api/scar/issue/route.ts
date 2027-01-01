import { NextRequest, NextResponse } from "next/server";
import { supplierPortalDb, portalDigest, randomPortalToken, portalSiteOrigin } from "../../../../lib/supplierPortalServer";
import { scarReturnLink, scarInviteReferenceSuffix } from "../../../../lib/scarReturnAccess";

export const runtime = "nodejs";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function reply(body: Record<string, unknown>, status = 200) {
  return NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

export async function POST(request: NextRequest) {
  try {
    const bearer = request.headers.get("authorization");
    if (!bearer?.startsWith("Bearer ")) return reply({ error: "Sign in required." }, 401);
    const db = supplierPortalDb();
    const { data: auth, error: authError } = await db.auth.getUser(bearer.slice(7));
    if (authError || !auth.user?.email) return reply({ error: "Sign in required." }, 401);
    const body = await request.json();
    const { tenantId, scarId, recipientEmail, recipientName, planDueDate } = body;
    if (typeof tenantId !== "string" || !uuid.test(tenantId) || typeof scarId !== "string" || !uuid.test(scarId) ||
      typeof recipientEmail !== "string" || recipientEmail.length > 254 ||
      (recipientName != null && (typeof recipientName !== "string" || recipientName.length > 200)) ||
      (planDueDate != null && (typeof planDueDate !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(planDueDate)))) {
      return reply({ error: "Valid SCAR, company, recipient and deadline required." }, 400);
    }
    const apiKey = process.env.RESEND_API_KEY;
    const from = process.env.RESEND_FROM_EMAIL;
    const origin = portalSiteOrigin();
    if (!apiKey || !from) return reply({ error: "Supplier email delivery is not configured." }, 503);
    const token = randomPortalToken();
    const { data: invitation, error } = await db.rpc("qualisphere_scar_prepare_invitation", {
      p_tenant_id: tenantId, p_scar_id: scarId, p_actor: auth.user.email,
      p_recipient_email: recipientEmail, p_recipient_name: recipientName || null,
      p_plan_due_date: planDueDate || null, p_token_digest: portalDigest(token),
    });
    if (error || !invitation?.challenge_id) {
      // Database errors can contain internal details. Do not return them to callers.
      return reply({ error: "Invitation not prepared. Verify your assignment, permissions, supplier, deadline and resend interval." }, 403);
    }
    // Fragment is not sent in the initial HTTP request or Referrer. The recipient
    // explicitly exchanges this one-time credential on the portal.
    const link = origin + "/supplier-portal#invite=" + token + scarInviteReferenceSuffix(invitation.recovery_reference);
    const returnLink = scarReturnLink(origin, invitation.recovery_reference);
    const validity = invitation.valid_days === 30 ? "30 days" : "24 hours";
    const accessInstructions = "\n\nThis link expires in " + validity + " and can only be used once." +
      (returnLink ? "\n\nTo return to this SCAR or request another secure access link, use: " + returnLink : "");
    const closed = invitation.stage === "closed";
    let sent = false;
    try {
      const result = await fetch("https://api.resend.com/emails", {
        method: "POST",
        signal: AbortSignal.timeout(8000),
        headers: { Authorization: "Bearer " + apiKey, "Content-Type": "application/json", "Idempotency-Key": "scar-invite-" + invitation.challenge_id },
        body: JSON.stringify({ from, to: [invitation.recipient],
          subject: closed ? "QualiSphere — Closed SCAR access" : "QualiSphere — Supplier Corrective Action Request",
          text: closed ? invitation.company_name + " has provided read-only access to your closed SCAR " + (invitation.scar_number || "") +
            ".\n\nOpen the secure supplier portal: " + link + accessInstructions : invitation.company_name + " has provided access to SCAR " + (invitation.scar_number || "") +
            ".\n\nView the current stage and response deadline in the secure portal." +
            "\n\nOpen the secure supplier portal: " + link + accessInstructions }),
      });
      sent = result.ok;
    } catch { sent = false; }
    const delivery = await db.rpc("qualisphere_scar_invitation_delivery", { p_challenge_id: invitation.challenge_id, p_sent: sent });
    return reply({ issued: true, delivered: sent, deliveryRecorded: !delivery.error,
      message: sent ? (closed ? "Read-only closed SCAR access link sent." : "Supplier invitation sent.") : "The secure invitation was prepared, but email delivery failed. Retry after one minute." });
  } catch {
    return reply({ error: "Supplier invitation service unavailable." }, 503);
  }
}
