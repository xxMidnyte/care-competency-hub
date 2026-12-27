import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireFacilityAccess } from "@/lib/serverAuth";

export async function GET(
  req: NextRequest,
  context: { params: Promise<{ facilityId: string }> }
) {
  const { facilityId } = await context.params;

  const auth = await requireFacilityAccess(req, facilityId, "manager");
  if (!auth.ok) return auth.response;

  const { data, error } = await supabaseAdmin
    .from("facility_assignment_stats")
    .select("*")
    .eq("facility_id", facilityId)
    .single();

  if (error) {
    console.error("facility_assignment_stats error:", error);
    return NextResponse.json({ error: "Failed to load stats" }, { status: 400 });
  }
  return NextResponse.json(data);
}
