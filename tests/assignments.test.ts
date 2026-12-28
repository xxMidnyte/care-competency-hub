import { test } from "node:test";
import assert from "node:assert/strict";
import { buildAssignmentRows, dueState, summarizeAssignments } from "../lib/assignments";

const TODAY = "2026-06-15";

test("due dates compare as plain dates: due today is not overdue", () => {
  assert.equal(dueState("2026-06-14", TODAY), "overdue");
  assert.equal(dueState("2026-06-15", TODAY), "due_soon");
  assert.equal(dueState("2026-06-22", TODAY), "due_soon");
  assert.equal(dueState("2026-06-23", TODAY), "on_track");
  assert.equal(dueState(null, TODAY), "none");
});

test("summary: completed items are never overdue; empty is 0%", () => {
  const rows = [
    { status: "completed", due_date: "2020-01-01" },
    { status: "assigned", due_date: "2020-01-01" },
    { status: "in_progress", due_date: null },
  ];
  assert.deepEqual(summarizeAssignments(rows, TODAY), { total: 3, completed: 1, overdue: 1, percent: 33 });
  assert.equal(summarizeAssignments([], TODAY).percent, 0);
});

test("new rows always carry the content snapshot the quiz is read from", () => {
  const [row] = buildAssignmentRows({
    orgId: "o",
    assignedBy: "u",
    competency: { id: "c", title: "T", content: '{"quiz":"1. Q"}', risk: "High" },
    staff: [{ id: "s", facility_id: "f" }],
    dueDate: "",
  });
  assert.equal(row.competency_content, '{"quiz":"1. Q"}');
  assert.equal(row.competency_risk, "High");
  assert.equal(row.facility_id, "f");
  assert.equal(row.due_date, null);
});

test("facility stats: only this facility's staff, and more than 1000 rows", async () => {
  process.env.NEXT_PUBLIC_SUPABASE_URL ||= "https://placeholder.supabase.co";
  process.env.SUPABASE_SERVICE_ROLE_KEY ||= "placeholder";
  const all: Record<string, object[]> = {
    staff_members: [
      { id: "s1", full_name: "Ann", role_title: null },
      { id: "s2", full_name: "Bo", role_title: "RN" },
    ],
    staff_competency_assignments: [
      ...Array.from({ length: 1500 }, () => ({ staff_id: "s2", status: "completed", due_date: null })),
      { staff_id: "s2", status: "assigned", due_date: "2020-01-01" },
      { staff_id: "other-facility", status: "assigned", due_date: "2020-01-01" },
    ],
  };
  const realFetch = globalThis.fetch;
  globalThis.fetch = (async (input: RequestInfo | URL) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const offset = Number(url.searchParams.get("offset") ?? 0);
    const limit = Math.min(1000, Number(url.searchParams.get("limit") ?? 1000));
    return Response.json(all[url.pathname.split("/").pop()!].slice(offset, offset + limit));
  }) as typeof fetch;
  try {
    const { loadFacilityStats } = await import("../lib/facilityStats");
    const { summary, staff } = await loadFacilityStats("org", "fac");
    assert.deepEqual(summary, { total: 1501, completed: 1500, overdue: 1, percent: 100 });
    assert.deepEqual(
      staff.map((s) => [s.full_name, s.overdue_count, s.next_due_date]),
      [["Bo", 1, "2020-01-01"], ["Ann", 0, null]]
    );
  } finally {
    globalThis.fetch = realFetch;
  }
});
