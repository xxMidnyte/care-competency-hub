import { NextRequest, NextResponse } from "next/server";
import { requireFacilityAccess } from "@/lib/serverAuth";
import { loadFacilityStats } from "@/lib/facilityStats";

export async function GET(
  req: NextRequest,
  context: { params: Promise<{ facilityId: string }> }
) {
  const { facilityId } = await context.params;

  const auth = await requireFacilityAccess(req, facilityId, "manager");
  if (!auth.ok) return auth.response;

  try {
    const { summary } = await loadFacilityStats(auth.orgId, facilityId);
    return NextResponse.json({
      facility_id: facilityId,
      total_assigned: summary.total,
      total_completed: summary.completed,
      overdue_count: summary.overdue,
      percentage_complete: summary.percent,
    });
  } catch (error) {
    console.error("facility stats error:", error);
    return NextResponse.json({ error: "Failed to load stats" }, { status: 500 });
  }
}
