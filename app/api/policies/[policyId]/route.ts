// app/api/policies/[policyId]/route.ts
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireUser, requireOrgMember, isUuid, type Role } from "@/lib/serverAuth";
import { policyStoragePath, pathBelongsToOrg } from "@/lib/policyFiles";

type Ctx = { params: Promise<{ policyId: string }> };

// Only these columns may be changed through PATCH. Notably NOT org_id,
// created_by, id, file_url ownership fields, etc.
const PATCHABLE = [
  "title",
  "description",
  "category",
  "tags",
  "facility_id",
  "is_archived",
  "file_url",
] as const;

/** Loads the policy (via admin) and verifies the caller belongs to its org. */
async function authorize(req: NextRequest, policyId: string, minRole: Role) {
  if (!isUuid(policyId)) {
    return { error: NextResponse.json({ error: "Invalid policyId" }, { status: 400 }) };
  }
  const user = await requireUser(req);
  if (!user.ok) return { error: user.response };

  const { data: policy, error } = await supabaseAdmin
    .from("policies")
    .select("*")
    .eq("id", policyId)
    .maybeSingle();

  if (error) {
    console.error("policy lookup error:", error);
    return { error: NextResponse.json({ error: "Failed to load policy" }, { status: 500 }) };
  }
  if (!policy) return { error: NextResponse.json({ error: "Forbidden." }, { status: 403 }) };

  const member = await requireOrgMember(req, policy.org_id, minRole);
  if (!member.ok) return { error: member.response };

  return { policy, auth: member };
}

export async function GET(req: NextRequest, context: Ctx) {
  const { policyId } = await context.params;
  const r = await authorize(req, policyId, "staff");
  if (r.error) return r.error;
  return NextResponse.json({ policy: r.policy }, { status: 200 });
}

export async function PATCH(req: NextRequest, context: Ctx) {
  const { policyId } = await context.params;
  const r = await authorize(req, policyId, "manager");
  if (r.error) return r.error;

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
  }

  const updates: Record<string, unknown> = {};
  for (const key of PATCHABLE) {
    if (key in body) updates[key] = (body as Record<string, unknown>)[key];
  }
  if (Object.keys(updates).length === 0) {
    return NextResponse.json({ error: "No valid fields to update" }, { status: 400 });
  }

  if ("file_url" in updates) {
    const p = policyStoragePath(updates.file_url as string);
    if (!p || !pathBelongsToOrg(p, r.policy.org_id)) {
      return NextResponse.json({ error: "Invalid file reference" }, { status: 400 });
    }
    updates.file_url = p;
  }

  if (updates.facility_id) {
    const { data: fac } = await supabaseAdmin
      .from("facilities")
      .select("id")
      .eq("id", updates.facility_id as string)
      .eq("org_id", r.policy.org_id)
      .maybeSingle();
    if (!fac) return NextResponse.json({ error: "Forbidden." }, { status: 403 });
  }

  const { data, error } = await supabaseAdmin
    .from("policies")
    .update(updates)
    .eq("id", policyId)
    .eq("org_id", r.policy.org_id)
    .select("*")
    .single();

  if (error) {
    console.error("PATCH /api/policies/[policyId] error:", error);
    return NextResponse.json({ error: "Failed to update policy" }, { status: 500 });
  }
  return NextResponse.json({ policy: data }, { status: 200 });
}

export async function DELETE(req: NextRequest, context: Ctx) {
  const { policyId } = await context.params;
  const r = await authorize(req, policyId, "admin");
  if (r.error) return r.error;

  const { error } = await supabaseAdmin
    .from("policies")
    .delete()
    .eq("id", policyId)
    .eq("org_id", r.policy.org_id);

  if (error) {
    console.error("DELETE /api/policies/[policyId] error:", error);
    return NextResponse.json({ error: "Failed to delete policy" }, { status: 500 });
  }
  return NextResponse.json({ success: true }, { status: 200 });
}
