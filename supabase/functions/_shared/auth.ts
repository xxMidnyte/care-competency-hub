// supabase/functions/_shared/auth.ts
// Shared guard for internal (server-to-server) edge functions.

function timingSafeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const x = enc.encode(a);
  const y = enc.encode(b);
  // Compare over the longer length so length differences don't short-circuit.
  let diff = x.length ^ y.length;
  const len = Math.max(x.length, y.length);
  for (let i = 0; i < len; i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

/**
 * Fail-CLOSED secret gate. Returns a Response to send back if the request
 * must be rejected, or null if it is allowed. If EDGE_FUNCTION_SECRET is not
 * configured the function refuses to run rather than silently being open.
 */
export function checkEdgeSecret(req: Request): Response | null {
  const secret = Deno.env.get("EDGE_FUNCTION_SECRET") || "";
  const reply = (status: number, error: string) =>
    new Response(JSON.stringify({ error }), {
      status,
      headers: { "Content-Type": "application/json" },
    });

  if (!secret) {
    console.error("EDGE_FUNCTION_SECRET is not set; refusing request.");
    return reply(500, "Server misconfigured");
  }
  const provided = req.headers.get("x-edge-secret") || "";
  if (!timingSafeEqual(provided, secret)) return reply(401, "Unauthorized");
  return null;
}
