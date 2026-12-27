// GET /api/policies/[policyId]/file -> { url } short-lived signed URL for the PDF.
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireUser, requireOrgMember, isUuid } from "@/lib/serverAuth";
import { POLICY_BUCKET, policyStoragePath, pathBelongsToOrg } from "@/lib/policyFiles";
import { rateLimit } from "@/lib/rateLimit";

const EXPIRES_IN = 300; // seconds

export async function GET(
  req: NextRequest,
  context: { params: Promise<{ policyId: string }> }
) {
  const { policyId } = await context.params;
  if (!isUuid(policyId)) {
    return NextResponse.json({ error: "Invalid policyId" }, { status: 400 });
  }

  const user = await requireUser(req);
  if (!user.ok) return user.response;
  const limited = rateLimit(`policy-file:${user.userId}`, 60, 60_000);
  if (limited) return limited;

  const { data: policy, error } = await supabaseAdmin
    .from("policies")
    .select("org_id, file_url")
    .eq("id", policyId)
    .maybeSingle();
  if (error) {
    console.error("policy file lookup error:", error);
    return NextResponse.json({ error: "Failed to load policy" }, { status: 500 });
  }
  if (!policy) return NextResponse.json({ error: "Forbidden." }, { status: 403 });

  const member = await requireOrgMember(req, policy.org_id, "staff");
  if (!member.ok) return member.response;

  const path = policyStoragePath(policy.file_url);
  // Never sign a path outside the policy's own org folder.
  if (!path || !pathBelongsToOrg(path, policy.org_id)) {
    return NextResponse.json({ error: "No file available for this policy." }, { status: 404 });
  }

  const { data, error: signErr } = await supabaseAdmin.storage
    .from(POLICY_BUCKET)
    .createSignedUrl(path, EXPIRES_IN);
  if (signErr || !data?.signedUrl) {
    console.error("createSignedUrl error:", signErr);
    return NextResponse.json({ error: "File not found." }, { status: 404 });
  }
  return NextResponse.json({ url: data.signedUrl, expiresIn: EXPIRES_IN });
}
