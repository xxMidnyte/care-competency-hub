import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireUser, requireOrgMember, isUuid } from "@/lib/serverAuth";

export async function POST(
  req: NextRequest,
  context: { params: Promise<{ id: string }> }
) {
  const { id: drillId } = await context.params;
  if (!isUuid(drillId)) {
    return NextResponse.json({ error: "Invalid drill id" }, { status: 400 });
  }

  const user = await requireUser(req);
  if (!user.ok) return user.response;

  const { data: drill } = await supabaseAdmin
    .from("drills")
    .select("org_id")
    .eq("id", drillId)
    .maybeSingle();
  if (!drill) return NextResponse.json({ error: "Forbidden." }, { status: 403 });

  const auth = await requireOrgMember(req, drill.org_id, "manager");
  if (!auth.ok) return auth.response;

  const { error } = await supabaseAdmin
    .from("drills")
    .update({ status: "completed", ended_at: new Date().toISOString() })
    .eq("id", drillId)
    .eq("org_id", auth.orgId);

  if (error) {
    console.error("drill complete error:", error);
    return NextResponse.json({ error: "Failed to complete drill" }, { status: 400 });
  }
  return NextResponse.json({ success: true });
}
