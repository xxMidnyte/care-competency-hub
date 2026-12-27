import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireOrgMember, isUuid } from "@/lib/serverAuth";

export async function POST(req: NextRequest) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  const { org_id, facility_id, drill_type, stations } = body;

  const auth = await requireOrgMember(req, org_id, "manager");
  if (!auth.ok) return auth.response;

  if (!isUuid(facility_id) || typeof drill_type !== "string" || !drill_type.trim()) {
    return NextResponse.json({ error: "Invalid facility_id or drill_type" }, { status: 400 });
  }
  if (
    !Array.isArray(stations) ||
    stations.length > 50 ||
    !stations.every((s) => typeof s === "string" && s.trim().length > 0 && s.length <= 200)
  ) {
    return NextResponse.json({ error: "Invalid stations" }, { status: 400 });
  }

  const { data: fac } = await supabaseAdmin
    .from("facilities")
    .select("id")
    .eq("id", facility_id)
    .eq("org_id", auth.orgId)
    .maybeSingle();
  if (!fac) return NextResponse.json({ error: "Forbidden." }, { status: 403 });

  const { data: drill, error } = await supabaseAdmin
    .from("drills")
    .insert({ org_id: auth.orgId, facility_id, drill_type })
    .select()
    .single();

  if (error || !drill) {
    console.error("drill insert error:", error);
    return NextResponse.json({ error: "Failed to create drill" }, { status: 400 });
  }

  const stationRows = (stations as string[]).map((name, index) => ({
    drill_id: drill.id,
    name,
    order_index: index,
  }));

  const { error: stErr } = await supabaseAdmin.from("drill_stations").insert(stationRows);
  if (stErr) {
    console.error("drill stations insert error:", stErr);
    // Don't leave a drill with no stations behind.
    await supabaseAdmin.from("drills").delete().eq("id", drill.id);
    return NextResponse.json({ error: "Failed to create drill stations" }, { status: 500 });
  }

  return NextResponse.json({ drill });
}
