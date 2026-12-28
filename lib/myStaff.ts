// lib/myStaff.ts
import { supabase } from "@/lib/supabaseClient";

export type MyStaff = { id: string; full_name: string | null; email: string | null };

/**
 * The signed-in user's staff profile in an org: by linked account first, then by email.
 * Resolves to null when there isn't one; throws if a lookup fails.
 */
export async function findMyStaff(
  orgId: string,
  user: { id: string; email?: string | null }
): Promise<MyStaff | null> {
  const lookup = async (column: "auth_user_id" | "email", value: string) => {
    const { data, error } = await supabase
      .from("staff_members")
      .select("id, full_name, email")
      .eq("org_id", orgId)
      .eq(column, value)
      .limit(1);
    if (error) throw error;
    return (data?.[0] as MyStaff | undefined) ?? null;
  };

  return (
    (await lookup("auth_user_id", user.id)) ??
    (user.email ? await lookup("email", user.email) : null)
  );
}
