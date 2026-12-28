// app/api/manager/facility/[facilityId]/overview/route.ts
import { NextRequest, NextResponse } from "next/server";
import { requireFacilityAccess } from "@/lib/serverAuth";
import { loadFacilityStats } from "@/lib/facilityStats";

export async function GET(
  req: NextRequest,
  ctx: { params: Promise<{ facilityId: string }> }
) {
  const { facilityId } = await ctx.params;

  const auth = await requireFacilityAccess(req, facilityId, "manager");
  if (!auth.ok) return auth.response;

  try {
    const { summary, staff } = await loadFacilityStats(auth.orgId, facilityId);
    return NextResponse.json({
      snapshot: {
        facility_id: facilityId,
        total_assigned: summary.total,
        total_completed: summary.completed,
        overdue_count: summary.overdue,
        completion_rate: summary.percent,
      },
      staff,
    });
  } catch (error) {
    console.error("Manager overview error:", error);
    return NextResponse.json({ error: "Failed to load overview" }, { status: 500 });
  }
}
