"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { supabase } from "@/lib/supabaseClient";
import { useOrg } from "@/hooks/useOrg";
import { ASSIGNMENTS_TABLE, dueState, isCompleted } from "@/lib/assignments";
import { findMyStaff, type MyStaff } from "@/lib/myStaff";
import {
  AlertTriangle,
  Clock,
  ArrowRight,
} from "lucide-react";

/* ----------------------------- Types ----------------------------- */

type Row = {
  id: string;
  competency_title: string | null;
  competency_risk: string | null;
  due_date: string | null;
  status: string | null; // assigned | in_progress | completed
  completed_at: string | null;
};

type StatusFilter =
  | "all"
  | "assigned"
  | "completed"
  | "overdue"
  | "due_soon";

/* ----------------------------- UI ----------------------------- */

const ui = {
  page: "min-h-screen bg-background text-foreground",
  wrap: "mx-auto max-w-6xl space-y-6 px-6 py-8",
  card: "rounded-2xl border border-border bg-card shadow-card",
  label:
    "text-[11px] font-semibold uppercase tracking-[0.16em] text-foreground/60",
  h1: "text-2xl font-semibold tracking-tight",
  h2: "text-sm font-semibold",
  p: "text-sm text-foreground/60",
  input:
    "w-full rounded-full border border-border bg-background px-3 py-2 text-sm text-foreground outline-none focus:ring-2 focus:ring-[color:var(--color-ring)]",
  btnPrimary:
    "inline-flex items-center gap-2 rounded-full bg-primary px-4 py-2 text-sm font-semibold text-primary-foreground shadow-card hover:opacity-90 disabled:opacity-60",
  btnSoft:
    "inline-flex items-center gap-2 rounded-full border border-border bg-background px-3 py-1.5 text-xs font-semibold shadow-card hover:opacity-90",
  msgErr:
    "rounded-2xl border border-red-500/30 bg-red-500/10 px-4 py-3 text-sm",
};

const chipWrap =
  "inline-flex rounded-full border border-border bg-muted p-1 text-xs";
const chipBtn =
  "rounded-full px-3 py-1 transition hover:bg-muted";

/* ----------------------------- Helpers ----------------------------- */

function normalizeRisk(risk: string | null | undefined) {
  const r = (risk || "").toLowerCase();
  if (r === "critical") return "critical";
  if (r === "high") return "high";
  if (r === "medium") return "medium";
  return "low";
}

function riskBadge(risk: string | null | undefined) {
  const r = normalizeRisk(risk);
  const base =
    "inline-flex items-center rounded-full border px-2 py-0.5 text-[11px] font-semibold";
  const cls =
    r === "critical"
      ? "border-red-500/30 bg-red-500/10 text-red-300"
      : r === "high"
      ? "border-orange-500/30 bg-orange-500/10 text-orange-300"
      : r === "medium"
      ? "border-yellow-500/30 bg-yellow-500/10 text-yellow-200"
      : "border-emerald-500/30 bg-emerald-500/10 text-emerald-200";

  return <span className={`${base} ${cls}`}>Risk: {r}</span>;
}

function dueBadge(due: string | null | undefined, completed: boolean) {
  if (completed) return null;
  const s = dueState(due);

  if (s === "overdue") {
    return (
      <span className="inline-flex items-center rounded-full border border-red-500/30 bg-red-500/10 px-2 py-0.5 text-[11px] font-semibold text-red-300">
        <AlertTriangle className="mr-1 h-3 w-3" />
        Overdue
      </span>
    );
  }

  if (s === "due_soon") {
    return (
      <span className="inline-flex items-center rounded-full border border-yellow-500/30 bg-yellow-500/10 px-2 py-0.5 text-[11px] font-semibold text-yellow-200">
        <Clock className="mr-1 h-3 w-3" />
        Due soon
      </span>
    );
  }

  return null;
}

/** An error whose message is meant for the user. */
class UserError extends Error {}

/* ----------------------------- Page ----------------------------- */

export default function MyCompetenciesPage() {
  const router = useRouter();
  const { loading: orgLoading, organizationId } = useOrg();

  const [staff, setStaff] = useState<MyStaff | null>(null);
  const [rows, setRows] = useState<Row[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<StatusFilter>("all");

  useEffect(() => {
    if (orgLoading) return;
    let cancelled = false;

    async function load() {
      if (!organizationId) throw new UserError("Unable to load your organization.");

      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user) return router.push("/login");

      const me = await findMyStaff(organizationId, auth.user);
      if (!me) {
        throw new UserError(
          "We couldn't find a staff profile linked to your account. Please contact your manager."
        );
      }

      const { data, error: loadError } = await supabase
        .from(ASSIGNMENTS_TABLE)
        .select("id, competency_title, competency_risk, due_date, status, completed_at")
        .eq("staff_id", me.id)
        .order("due_date", { ascending: true });
      if (loadError) throw loadError;
      if (cancelled) return;

      setStaff(me);
      setRows((data ?? []) as Row[]);
    }

    load()
      .catch((err) => {
        console.error("My competencies load error:", err);
        if (!cancelled) {
          setError(err instanceof UserError ? err.message : "Unable to load your competencies.");
        }
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, [orgLoading, organizationId, router]);

  /* ---------- Derived ---------- */
  const filtered = useMemo(() => {
    const q = search.toLowerCase();
    return rows.filter((a) => {
      const completed = isCompleted(a.status);
      if (filter === "assigned" && completed) return false;
      if (filter === "completed" && !completed) return false;
      if (filter === "overdue" || filter === "due_soon") {
        if (completed || dueState(a.due_date) !== filter) return false;
      }
      return !q || (a.competency_title ?? "").toLowerCase().includes(q);
    });
  }, [rows, search, filter]);

  const summary = useMemo(() => {
    const open = rows.filter((a) => !isCompleted(a.status));
    const count = (state: string) => open.filter((a) => dueState(a.due_date) === state).length;
    return [
      { label: "Assigned", value: open.length },
      { label: "Overdue", value: count("overdue") },
      { label: "Due soon", value: count("due_soon") },
      { label: "Completed", value: rows.length - open.length },
    ];
  }, [rows]);

  /* ---------- Render ---------- */

  if (loading) {
    return (
      <div className={ui.page}>
        <div className={ui.wrap}>
          <div className={`${ui.card} p-5`}>Loading your competencies…</div>
        </div>
      </div>
    );
  }

  return (
    <div className={ui.page}>
      <div className={ui.wrap}>
        <div>
          <h1 className={ui.h1}>My competencies</h1>
          {staff && <p className={ui.p}>{staff.full_name || staff.email}</p>}
        </div>

        {error && <div className={ui.msgErr}>{error}</div>}

        {staff && (
          <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
            {summary.map((s) => (
              <div key={s.label} className={`${ui.card} p-4`}>
                <div className={ui.label}>{s.label}</div>
                <div className="mt-1 text-2xl font-semibold">{s.value}</div>
              </div>
            ))}
          </div>
        )}

        {/* Filters */}
        <div className="flex justify-between">
          <div className={chipWrap}>
            {["all", "assigned", "due_soon", "overdue", "completed"].map((k) => (
              <button
                key={k}
                className={`${chipBtn} ${filter === k ? "bg-card" : ""}`}
                onClick={() => setFilter(k as StatusFilter)}
              >
                {k.replace("_", " ")}
              </button>
            ))}
          </div>

          <input
            className={ui.input}
            placeholder="Search…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
        </div>

        {/* List */}
        <div className="space-y-3">
          {staff && !error && filtered.length === 0 && (
            <div className={`${ui.card} p-5 ${ui.p}`}>
              {rows.length === 0
                ? "You don't have any competencies assigned yet."
                : "No competencies match your filters."}
            </div>
          )}

          {filtered.map((a) => {
            const completed = isCompleted(a.status);

            return (
              <div key={a.id} className={`${ui.card} flex items-center justify-between gap-4 p-4`}>
                <div>
                  <div className="font-semibold">{a.competency_title || "Untitled competency"}</div>
                  <div className="mt-1 flex gap-2">
                    {riskBadge(a.competency_risk)}
                    {dueBadge(a.due_date, completed)}
                  </div>
                  <div className="mt-1 text-xs text-foreground/60">
                    {completed
                      ? `Completed ${a.completed_at?.slice(0, 10) ?? ""}`
                      : `Due ${a.due_date ?? "—"}`}
                  </div>
                </div>

                {/* Review, quiz and evidence happen on the assignment page */}
                <Link
                  href={`/dashboard/assignments/${a.id}`}
                  className={completed ? ui.btnSoft : ui.btnPrimary}
                >
                  {completed ? "View" : "Open"} <ArrowRight className="h-4 w-4" />
                </Link>
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}
