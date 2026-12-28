// app/dashboard/admin/FeatureFlagManager.tsx
"use client";

import { useEffect, useState } from "react";
import { supabase } from "@/lib/supabaseClient";
import type { OrganizationContext } from "@/lib/userContext";
import {
  FEATURES,
  FEATURE_KEYS,
  resolveFeatures,
  withFeature,
  type FeatureFlags,
  type OrgFeatureKey,
} from "@/lib/features";

type OrgRow = {
  id: string;
  name: string | null;
  is_dev_org: boolean | null;
  feature_flags: FeatureFlags | null;
};

const VISIBLE_KEYS = FEATURE_KEYS.filter((k) => !FEATURES[k].hidden);

/**
 * Org admins see their features read-only (they're plan entitlements, and the database
 * rejects changes from them). Platform devs can pick any organization and switch features.
 */
export function FeatureFlagManager({ org }: { org: OrganizationContext | null }) {
  const isPlatformDev = org?.role === "dev" && org.isDevOrg;

  const [orgs, setOrgs] = useState<OrgRow[]>([]);
  const [selectedId, setSelectedId] = useState("");
  const [savingKey, setSavingKey] = useState<OrgFeatureKey | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isPlatformDev) return;
    let cancelled = false;

    async function loadOrgs() {
      const { data, error: loadError } = await supabase
        .from("organizations")
        .select("id, name, is_dev_org, feature_flags")
        .order("name", { ascending: true });
      if (cancelled) return;

      if (loadError) {
        console.error("Organizations load error:", loadError);
        setError("Unable to load organizations.");
        return;
      }
      const rows = (data ?? []) as OrgRow[];
      setOrgs(rows);
      setSelectedId((rows.find((o) => !o.is_dev_org) ?? rows[0])?.id ?? "");
    }

    loadOrgs();
    return () => {
      cancelled = true;
    };
  }, [isPlatformDev]);

  const selected = orgs.find((o) => o.id === selectedId) ?? null;
  const features = isPlatformDev
    ? selected && resolveFeatures(selected.feature_flags, !!selected.is_dev_org)
    : org?.features ?? null;
  const canToggle = isPlatformDev && !!selected && !selected.is_dev_org;

  async function toggle(key: OrgFeatureKey) {
    if (!canToggle || !selected || !features || savingKey) return;

    const next = withFeature(selected.feature_flags, key, !features[key]);
    setSavingKey(key);
    setError(null);
    setMessage(null);

    // .select() so a write blocked by row-level security shows as an error, not a success
    const { data, error: saveError } = await supabase
      .from("organizations")
      .update({ feature_flags: next })
      .eq("id", selected.id)
      .select("id");

    if (saveError || !data?.length) {
      console.error("Feature toggle error:", saveError);
      setError(saveError?.message || "The change was not saved.");
    } else {
      setOrgs((prev) =>
        prev.map((o) => (o.id === selected.id ? { ...o, feature_flags: next } : o))
      );
      setMessage(
        `${FEATURES[key].label} turned ${features[key] ? "off" : "on"} for ${
          selected.name ?? "this organization"
        }.`
      );
    }
    setSavingKey(null);
  }

  return (
    <section className="space-y-3">
      <h2 className="text-sm font-semibold text-foreground">Features</h2>
      <p className="max-w-xl text-xs text-muted-foreground">
        {isPlatformDev
          ? "Choose an organization and switch its features on or off. Users see the change on their next page load."
          : "What's included for your organization. Contact us to change your plan."}
      </p>

      {isPlatformDev && (
        <select
          aria-label="Organization"
          value={selectedId}
          onChange={(e) => {
            setSelectedId(e.target.value);
            setMessage(null);
            setError(null);
          }}
          disabled={savingKey !== null}
          className="w-full max-w-sm rounded-xl border border-border bg-background px-3 py-2 text-sm text-foreground outline-none focus:ring-2 focus:ring-[color:var(--color-ring)]"
        >
          {orgs.length === 0 && <option value="">No organizations</option>}
          {orgs.map((o) => (
            <option key={o.id} value={o.id}>
              {o.name || "Unnamed organization"}
              {o.is_dev_org ? " (dev org)" : ""}
            </option>
          ))}
        </select>
      )}

      {selected?.is_dev_org && (
        <p className="text-xs text-muted-foreground">Dev orgs always have every feature on.</p>
      )}
      {error && (
        <div className="rounded-2xl border border-red-500/30 bg-red-500/10 px-4 py-3 text-sm text-foreground">
          {error}
        </div>
      )}
      {message && (
        <div className="rounded-2xl border border-primary/30 bg-primary/10 px-4 py-3 text-sm text-foreground">
          {message}
        </div>
      )}

      {features && (
        <div className="grid gap-3 md:grid-cols-2">
          {VISIBLE_KEYS.map((key) => {
            const enabled = features[key];
            const text = savingKey === key ? "…" : enabled ? "On" : "Off";
            const tone = enabled
              ? "border-primary/40 bg-primary/15 text-foreground"
              : "border-border bg-background text-muted-foreground";

            return (
              <div
                key={key}
                className="flex items-center justify-between gap-4 rounded-2xl border border-border bg-card p-4 shadow-card"
              >
                <div className="text-sm font-semibold text-foreground">{FEATURES[key].label}</div>
                {canToggle ? (
                  <button
                    type="button"
                    role="switch"
                    aria-checked={enabled}
                    aria-label={FEATURES[key].label}
                    onClick={() => toggle(key)}
                    disabled={savingKey !== null}
                    className={`min-w-14 rounded-full border px-3 py-1 text-xs font-semibold transition hover:opacity-80 disabled:opacity-60 focus:outline-none focus:ring-2 focus:ring-[color:var(--color-ring)] ${tone}`}
                  >
                    {text}
                  </button>
                ) : (
                  <span className={`rounded-full border px-3 py-1 text-xs font-semibold ${tone}`}>
                    {text}
                  </span>
                )}
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}
