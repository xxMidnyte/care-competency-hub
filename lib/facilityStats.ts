// lib/facilityStats.ts — server only. Facility totals, computed from the assignments table.
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import {
  ASSIGNMENTS_TABLE,
  isCompleted,
  summarizeAssignments,
  todayDate,
  type AssignmentStatusRow,
} from "@/lib/assignments";

type StaffRow = { id: string; full_name: string | null; role_title: string | null };
type Row = AssignmentStatusRow & { staff_id: string };

const PAGE = 1000; // Supabase returns at most 1000 rows per request

async function fetchAll<T>(
  page: (from: number, to: number) => PromiseLike<{ data: unknown; error: unknown }>
): Promise<T[]> {
  const out: T[] = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await page(from, from + PAGE - 1);
    if (error) throw error;
    const rows = (data ?? []) as T[];
    out.push(...rows);
    if (rows.length < PAGE) return out;
  }
}

/** Assignments count toward the facility the staff member is in now. */
export async function loadFacilityStats(orgId: string, facilityId: string) {
  const [staff, orgRows] = await Promise.all([
    fetchAll<StaffRow>((from, to) =>
      supabaseAdmin
        .from("staff_members")
        .select("id, full_name, role_title")
        .eq("org_id", orgId)
        .eq("facility_id", facilityId)
        .order("id")
        .range(from, to)
    ),
    fetchAll<Row>((from, to) =>
      supabaseAdmin
        .from(ASSIGNMENTS_TABLE)
        .select("id, staff_id, status, due_date")
        .eq("org_id", orgId)
        .order("id")
        .range(from, to)
    ),
  ]);

  const today = todayDate();
  const byStaff = new Map<string, Row[]>(staff.map((s) => [s.id, []]));
  for (const r of orgRows) byStaff.get(r.staff_id)?.push(r);

  return {
    summary: summarizeAssignments([...byStaff.values()].flat(), today),
    staff: staff
      .map((s) => {
        const rows = byStaff.get(s.id) ?? [];
        const dueDates = rows
          .filter((r) => !isCompleted(r.status) && r.due_date)
          .map((r) => r.due_date as string)
          .sort();
        return {
          staff_id: s.id,
          full_name: s.full_name,
          role_title: s.role_title,
          facility_id: facilityId,
          overdue_count: summarizeAssignments(rows, today).overdue,
          next_due_date: dueDates[0] ?? null,
        };
      })
      .sort(
        (a, b) =>
          b.overdue_count - a.overdue_count || (a.full_name ?? "").localeCompare(b.full_name ?? "")
      ),
  };
}
