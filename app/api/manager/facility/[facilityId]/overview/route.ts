// app/api/manager/facility/[facilityId]/overview/route.ts
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin as supabase } from "@/lib/supabaseAdmin";
import { requireFacilityAccess } from "@/lib/serverAuth";

type ParamsPromise = Promise<{ facilityId: string }>;

export async function GET(
  req: NextRequest,
  ctx: { params: ParamsPromise }
) {
  const { facilityId } = await ctx.params;

  const auth = await requireFacilityAccess(req, facilityId, "manager");
  if (!auth.ok) return auth.response;

  // 1) overall snapshot
  const { data: snapshot, error: snapErr } = await supabase
    .from("facility_dashboard_snapshot")
    .select("*")
    .eq("facility_id", facilityId)
    .maybeSingle();

  if (snapErr) {
    console.error("Manager snapshot error", snapErr);
    return NextResponse.json(
      { error: "Failed to load snapshot" },
      { status: 500 }
    );
  }

  // 2) staff compliance summary
  const { data: staffRows, error: staffErr } = await supabase
    .from("staff_compliance_summary")
    .select("*")
    .eq("facility_id", facilityId);

  if (staffErr) {
    console.error("Manager staff summary error", staffErr);
    return NextResponse.json(
      { error: "Failed to load staff" },
      { status: 500 }
    );
  }

  return NextResponse.json(
    {
      snapshot,
      staff: staffRows,
    },
    { status: 200 }
  );
}
