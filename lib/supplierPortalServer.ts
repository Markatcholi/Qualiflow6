import "server-only";
import { createClient } from "@supabase/supabase-js";
import { createHash, randomBytes } from "node:crypto";

// Server-side only. Never import this module into a client component.
export function supplierPortalDb() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL || process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error("Supplier portal service unavailable.");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

export function randomPortalToken() { return randomBytes(32).toString("base64url"); }
export function validPortalToken(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{43}$/.test(value);
}
export function portalDigest(token: string) {
  return createHash("sha256").update(token, "utf8").digest("hex");
}
export function portalSiteOrigin() {
  const url = new URL(process.env.NEXT_PUBLIC_SITE_URL || process.env.SITE_URL || "");
  if (url.protocol !== "https:" || url.username || url.password) throw new Error("HTTPS supplier portal URL required.");
  return url.origin;
}
export const PORTAL_COOKIE = "__Secure-qualisphere_supplier";
export const PORTAL_COOKIE_OPTIONS = { httpOnly: true, secure: true, sameSite: "strict" as const, path: "/supplier-portal" };
