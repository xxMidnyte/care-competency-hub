// lib/apiFetch.ts
// Client-side fetch wrapper that attaches the current Supabase access token.
import { supabase } from "@/lib/supabaseClient";

export async function apiFetch(input: string, init: RequestInit = {}): Promise<Response> {
  const { data } = await supabase.auth.getSession();
  const headers = new Headers(init.headers);
  if (data.session?.access_token) {
    headers.set("Authorization", `Bearer ${data.session.access_token}`);
  }
  return fetch(input, { ...init, headers });
}
