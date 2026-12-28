// lib/assignments.ts — competency assignments live in ONE table: staff_competency_assignments.
//
// Staff change their own rows only through the assignment_* database functions, which
// enforce review, quiz and evidence (supabase/rls/0005). Always create rows with
// buildAssignmentRows(): the saved content snapshot is what the quiz is read from.

export const ASSIGNMENTS_TABLE = "staff_competency_assignments";

export const NO_CONTENT = "(No detailed content stored.)";

export type AssignableCompetency = {
  id: string;
  title: string | null;
  content?: string | null;
  risk?: string | null;
  risk_level?: string | null;
};

export type AssignableStaff = { id: string; facility_id?: string | null };

export function buildAssignmentRows(input: {
  orgId: string;
  assignedBy: string | null;
  competency: AssignableCompetency;
  staff: AssignableStaff[];
  dueDate?: string | null;
  notes?: string | null;
}) {
  const { competency } = input;
  return input.staff.map((s) => ({
    org_id: input.orgId,
    staff_id: s.id,
    facility_id: s.facility_id ?? null,
    competency_id: competency.id,
    competency_title: competency.title,
    competency_content: competency.content || NO_CONTENT,
    competency_risk: competency.risk_level ?? competency.risk ?? null,
    assigned_by: input.assignedBy,
    due_date: input.dueDate || null,
    notes: input.notes || null,
    status: "assigned",
  }));
}

export const isCompleted = (status: string | null | undefined) =>
  (status ?? "").toLowerCase() === "completed";

/** Today as YYYY-MM-DD in the local time zone (UTC on the server). */
export function todayDate(now = new Date()) {
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

/** due_date is a plain date, so compare it as one: due today is not overdue. */
export function dueState(due: string | null | undefined, today = todayDate()) {
  if (!due) return "none";
  const d = due.slice(0, 10);
  if (d < today) return "overdue";
  return (Date.parse(d) - Date.parse(today)) / 86_400_000 <= 7 ? "due_soon" : "on_track";
}

export type AssignmentStatusRow = { status: string | null; due_date: string | null };

export function summarizeAssignments(rows: AssignmentStatusRow[], today = todayDate()) {
  const total = rows.length;
  const completed = rows.filter((r) => isCompleted(r.status)).length;
  const overdue = rows.filter(
    (r) => !isCompleted(r.status) && dueState(r.due_date, today) === "overdue"
  ).length;
  return { total, completed, overdue, percent: total ? Math.round((completed / total) * 100) : 0 };
}
