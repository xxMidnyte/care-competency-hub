// app/api/drills/stations/[stationId]/route.ts
// Public (QR check-in): returns only the station's display name.
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { isUuid } from "@/lib/serverAuth";
import { rateLimit, clientIp } from "@/lib/rateLimit";

export async function GET(
  req: NextRequest,
  context: { params: Promise<{ stationId: string }> }
) {
  const limited = rateLimit(`station:${clientIp(req)}`, 60, 60_000);
  if (limited) return limited;

  const { stationId } = await context.params;
  if (!isUuid(stationId)) {
    return NextResponse.json({ error: "Invalid station" }, { status: 400 });
  }

  const { data, error } = await supabaseAdmin
    .from("drill_stations")
    .select("id, name")
    .eq("id", stationId)
    .maybeSingle();

  if (error) {
    console.error("station lookup error:", error);
    return NextResponse.json({ error: "Failed to load station" }, { status: 500 });
  }
  if (!data) return NextResponse.json({ error: "Station not found" }, { status: 404 });
  return NextResponse.json({ id: data.id, name: data.name });
}
