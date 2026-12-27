// lib/serverAuth.ts
// Server-only helpers: authenticate the caller from their Supabase JWT and
// authorize them against an organization / facility. NEVER trust org_id,
// facility_id, etc. from the request body without going through these.
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";

export type Role = "dev" | "owner" | "admin" | "manager" | "staff";

const RANK: Record<string, number> = {
  dev: 4,
  owner: 3,
  admin: 3,
  manager: 2,
  staff: 1,
};

const UUID_RE = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
export const isUuid = (v: unknown): v is string =>
  typeof v === "string" && UUID_RE.test(v);

export type AuthOk = { ok: true; userId: string; email: string | null };
export type AuthFail = { ok: false; response: NextResponse };

function fail(status: number, error: string): AuthFail {
  return { ok: false, response: NextResponse.json({ error }, { status }) };
}

/** Verifies the `Authorization: Bearer <jwt>` header. */
export async function requireUser(req: Request | NextRequest): Promise<AuthOk | AuthFail> {
  const header = req.headers.get("authorization") ?? "";
  const token = header.toLowerCase().startsWith("bearer ") ? header.slice(7).trim() : "";
  if (!token) return fail(401, "Authentication required.");

  const { data, error } = await supabaseAdmin.auth.getUser(token);
  if (error || !data.user) return fail(401, "Invalid or expired session.");
  return { ok: true, userId: data.user.id, email: data.user.email ?? null };
}

/** Caller must belong to `orgId` with at least `minRole`. */
export async function requireOrgMember(
  req: Request | NextRequest,
  orgId: unknown,
  minRole: Role = "staff"
): Promise<(AuthOk & { orgId: string; role: string }) | AuthFail> {
  const auth = await requireUser(req);
  if (!auth.ok) return auth;
  if (!isUuid(orgId)) return fail(400, "Invalid organization id.");

  const { data, error } = await supabaseAdmin
    .from("organization_members")
    .select("role")
    .eq("user_id", auth.userId)
    .eq("organization_id", orgId)
    .limit(1)
    .maybeSingle();

  if (error) {
    console.error("requireOrgMember lookup error:", error);
    return fail(500, "Could not verify access.");
  }
  // Same message for "not a member" and "no such org" to avoid leaking existence.
  if (!data) return fail(403, "Forbidden.");
  if ((RANK[data.role as string] ?? 0) < RANK[minRole]) return fail(403, "Forbidden.");

  return { ...auth, orgId, role: data.role as string };
}

/** Resolves the facility's org server-side, then checks membership. */
export async function requireFacilityAccess(
  req: Request | NextRequest,
  facilityId: unknown,
  minRole: Role = "staff"
): Promise<(AuthOk & { orgId: string; facilityId: string; role: string }) | AuthFail> {
  const auth = await requireUser(req);
  if (!auth.ok) return auth;
  if (!isUuid(facilityId)) return fail(400, "Invalid facilityId.");

  const { data: facility, error } = await supabaseAdmin
    .from("facilities")
    .select("org_id")
    .eq("id", facilityId)
    .maybeSingle();

  if (error) {
    console.error("requireFacilityAccess lookup error:", error);
    return fail(500, "Could not verify access.");
  }
  if (!facility) return fail(403, "Forbidden.");

  const member = await requireOrgMember(req, facility.org_id, minRole);
  if (!member.ok) return member;
  return { ...member, facilityId };
}
