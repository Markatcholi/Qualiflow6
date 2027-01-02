import { NextRequest, NextResponse } from "next/server";
import { supplierPortalDb, portalDigest, randomPortalToken, validPortalToken, portalSiteOrigin, PORTAL_COOKIE, PORTAL_COOKIE_OPTIONS } from "../../../lib/supplierPortalServer";

export const runtime = "nodejs";
function reply(body: Record<string, unknown>, status = 200) {
  return NextResponse.json(body, { status, headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
}
function sameOrigin(request: NextRequest) {
  try { return request.headers.get("origin") === portalSiteOrigin(); } catch { return false; }
}

export async function POST(request: NextRequest) {
  if (!sameOrigin(request)) return reply({ error: "Request not permitted." }, 403);
  try {
    const { token } = await request.json();
    if (!validPortalToken(token)) return reply({ error: "Invitation invalid or expired." }, 401);
    const session = randomPortalToken();
    const { data, error } = await supplierPortalDb().rpc("qualisphere_supplier_exchange", {
      p_token_digest: portalDigest(token), p_session_digest: portalDigest(session),
    });
    if (error || data !== true) return reply({ error: "Invitation invalid, used or expired. Select Request a New Secure Access Link if available, or contact the issuing company." }, 401);
    const response = reply({ authenticated: true });
    response.cookies.set(PORTAL_COOKIE, session, { ...PORTAL_COOKIE_OPTIONS, maxAge: 8 * 60 * 60 });
    return response;
  } catch { return reply({ error: "Supplier portal unavailable." }, 503); }
}

export async function GET(request: NextRequest) {
  const session = request.cookies.get(PORTAL_COOKIE)?.value;
  if (!validPortalToken(session)) return reply({ error: "Supplier invitation required." }, 401);
  try {
    const { data, error } = await supplierPortalDb().rpc("qualisphere_supplier_session_view", { p_session_digest: portalDigest(session) });
    if (error || !data) return reply({ error: "Session unavailable or expired." }, 401);
    return reply({ record: data });
  } catch { return reply({ error: "Supplier portal unavailable." }, 503); }
}

export async function DELETE(request: NextRequest) {
  if (!sameOrigin(request)) return reply({ error: "Request not permitted." }, 403);
  const session = request.cookies.get(PORTAL_COOKIE)?.value;
  if (validPortalToken(session)) {
    try {
      const { error } = await supplierPortalDb().rpc("qualisphere_supplier_session_logout", { p_session_digest: portalDigest(session) });
      if (error) return reply({ error: "Sign-out unavailable. Try again." }, 503);
    } catch { return reply({ error: "Sign-out unavailable. Try again." }, 503); }
  }
  const response = reply({ signedOut: true });
  response.cookies.set(PORTAL_COOKIE, "", { ...PORTAL_COOKIE_OPTIONS, maxAge: 0 });
  return response;
}
