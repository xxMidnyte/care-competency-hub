// lib/rateLimit.ts
// Best-effort in-memory sliding-window rate limiter.
//
// NOTE: state is per server instance. On serverless platforms (e.g. Vercel)
// each warm instance keeps its own counters, so this blunts bursts and
// accidental loops but is not a hard global limit. For a hard guarantee,
// back this with Redis/Upstash or a Supabase table.
import { NextResponse } from "next/server";

const buckets = new Map<string, number[]>();
let lastSweep = 0;

export function clientIp(req: Request): string {
  const fwd = req.headers.get("x-forwarded-for");
  if (fwd) return fwd.split(",")[0].trim();
  return req.headers.get("x-real-ip") ?? "unknown";
}

/**
 * Returns a 429 response if `key` exceeded `limit` hits within `windowMs`,
 * otherwise null (and records the hit).
 */
export function rateLimit(key: string, limit: number, windowMs: number): NextResponse | null {
  const now = Date.now();

  // Occasionally drop stale buckets so the map can't grow without bound.
  if (now - lastSweep > 60_000) {
    lastSweep = now;
    for (const [k, hits] of buckets) {
      if (!hits.length || now - hits[hits.length - 1] > 3_600_000) buckets.delete(k);
    }
  }

  const hits = (buckets.get(key) ?? []).filter((t) => now - t < windowMs);
  if (hits.length >= limit) {
    buckets.set(key, hits);
    const retryAfter = Math.max(1, Math.ceil((windowMs - (now - hits[0])) / 1000));
    return NextResponse.json(
      { error: "Too many requests. Please slow down and try again shortly." },
      { status: 429, headers: { "Retry-After": String(retryAfter) } }
    );
  }
  hits.push(now);
  buckets.set(key, hits);
  return null;
}
