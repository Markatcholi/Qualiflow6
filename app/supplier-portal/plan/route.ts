import { NextRequest, NextResponse } from "next/server";
import { supplierPortalDb, portalDigest, validPortalToken, portalSiteOrigin, PORTAL_COOKIE } from "../../../lib/supplierPortalServer";
import { normalizeScarPlan, planIsComplete } from "../../../lib/scarPlan";

export const runtime = "nodejs";
function reply(body: Record<string, unknown>, status = 200) {
  return NextResponse.json(body, { status, headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
}
function sameOrigin(request: NextRequest) {
  try { return request.headers.get("origin") === portalSiteOrigin(); } catch { return false; }
}
export async function GET(request: NextRequest) {
  const session = request.cookies.get(PORTAL_COOKIE)?.value;
  if (!validPortalToken(session)) return reply({ error: "Supplier session unavailable. Open a valid invitation." }, 401);
  try {
    const { data, error } = await supplierPortalDb().rpc("qualisphere_supplier_plan_state", { p_session_digest: portalDigest(session) });
    if (error) return reply({ error: "Unable to load corrective action plan." }, 503);
    if (!data) return reply({ error: "Supplier session unavailable or expired." }, 401);
    return reply({ plan: data });
  } catch { return reply({ error: "Supplier portal unavailable." }, 503); }
}
export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) return reply({ error: "Request not permitted." }, 403);
  const session = request.cookies.get(PORTAL_COOKIE)?.value;
  if (!validPortalToken(session)) return reply({ error: "Supplier session unavailable." }, 401);
  try {
    const raw = await request.text();
    if (raw.length > 60000) return reply({ error: "Plan exceeds the size limit." }, 413);
    let body: any;
    try { body = JSON.parse(raw); } catch { return reply({ error: "Valid plan required." }, 400); }
    if (!body || typeof body !== "object" || Array.isArray(body) ||
      !Number.isSafeInteger(body.cycle) || body.cycle < 1 || body.cycle > 2147483647 ||
      !["save", "submit"].includes(body.action)) return reply({ error: "Valid plan cycle and action required." }, 400);
    const response = normalizeScarPlan(body.response);
    const submit = body.action === "submit";
    const signer = typeof body.signerName === "string" ? body.signerName.trim() : "";
    if (!response || (submit && (!planIsComplete(response) || !signer || signer.length > 200 || body.attested !== true)))
      return reply({ error: "Complete the required fields and electronic signature before submitting." }, 400);
    const { data, error } = await supplierPortalDb().rpc("qualisphere_supplier_write_plan", {
      p_session_digest: portalDigest(session), p_cycle: body.cycle, p_response: response, p_submit: submit,
      p_signer_name: submit ? signer : null, p_attested: submit && body.attested === true,
    });
    if (error) {
      if (error.code === "42501") return reply({ error: "Supplier session unavailable or expired." }, 401);
      if (error.code === "55000" || error.code === "23505") return reply({ error: "The plan stage has changed or an evidence upload is pending. Refresh the SCAR." }, 409);
      if (["22023", "22007", "22008"].includes(error.code)) return reply({ error: "Check the required plan fields, completion date and signature." }, 400);
      return reply({ error: "Unable to save the plan." }, 503);
    }
    return reply({ result: data });
  } catch { return reply({ error: "Supplier portal unavailable." }, 503); }
}
