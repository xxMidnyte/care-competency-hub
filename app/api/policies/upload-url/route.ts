// POST /api/policies/upload-url { orgId, filename } -> { path, token }
// The browser then uploads straight to storage with uploadToSignedUrl(), so no
// storage.objects policies are needed and files never pass through this server.
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireOrgMember } from "@/lib/serverAuth";
import { POLICY_BUCKET, sanitizeFileName } from "@/lib/policyFiles";
import { rateLimit } from "@/lib/rateLimit";

export async function POST(req: NextRequest) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
  }

  const auth = await requireOrgMember(req, body.orgId, "manager");
  if (!auth.ok) return auth.response;
  const limited = rateLimit(`policy-upload:${auth.userId}`, 20, 60_000);
  if (limited) return limited;

  const filename = typeof body.filename === "string" ? body.filename : "";
  if (!/\.pdf$/i.test(filename) || filename.length > 200) {
    return NextResponse.json({ error: "Only PDF files are allowed." }, { status: 400 });
  }

  const path = `${auth.orgId}/${Date.now()}_${sanitizeFileName(filename)}`;
  const { data, error } = await supabaseAdmin.storage
    .from(POLICY_BUCKET)
    .createSignedUploadUrl(path);
  if (error || !data) {
    console.error("createSignedUploadUrl error:", error);
    return NextResponse.json({ error: "Could not start upload." }, { status: 500 });
  }
  return NextResponse.json({ path: data.path, token: data.token });
}
