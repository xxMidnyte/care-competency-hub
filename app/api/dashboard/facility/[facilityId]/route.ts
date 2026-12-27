// app/api/dashboard/facility/[facilityId]/route.ts
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireFacilityAccess } from "@/lib/serverAuth";

/** GET /api/dashboard/facility/[facilityId] — facility info + staff list. */
export async function GET(
  req: NextRequest,
  context: { params: Promise<{ facilityId: string }> }
) {
  const { facilityId } = await context.params;

  const auth = await requireFacilityAccess(req, facilityId, "manager");
  if (!auth.ok) return auth.response;

  const { data: facility, error: facilityErr } = await supabaseAdmin
    .from("facilities")
    .select("*")
    .eq("id", facilityId)
    .eq("org_id", auth.orgId)
    .single();

  if (facilityErr) {
    console.error("facility load error:", facilityErr);
    return NextResponse.json({ error: "Failed to load facility" }, { status: 500 });
  }

  const { data: staff, error: staffErr } = await supabaseAdmin
    .from("staff_members")
    .select("id, full_name, email, org_id, facility_id")
    .eq("facility_id", facilityId)
    .eq("org_id", auth.orgId);

  if (staffErr) {
    console.error("facility staff error:", staffErr);
    return NextResponse.json({ error: "Failed to load facility staff" }, { status: 500 });
  }

  return NextResponse.json({ facility, staff: staff ?? [] }, { status: 200 });
}
