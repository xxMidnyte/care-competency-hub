// lib/features.ts — the ONE place that defines org features.
//
// Source of truth: organizations.feature_flags (JSON). Only platform devs can change it
// (see app_guard_org_columns in supabase/rls/0001). Dev orgs (organizations.is_dev_org)
// always have everything on. To add a feature, add it here and guard its pages with
// hasFeature() or <PremiumFeatureGuard>.

export type FeatureFlags = Record<string, boolean | undefined>;

export type OrgFeatureKey =
  | "policy_hub"
  | "survey_shield"
  | "ai_builder"
  | "tracks"
  | "facilities";

export type OrgFeatures = Record<OrgFeatureKey, boolean>;

type FeatureDef = {
  label: string;
  /** Key in organizations.feature_flags. */
  flag: string;
  /** Older names for the same feature: still read, removed on the next save. */
  legacyFlags?: string[];
  /** Used when no flag is stored for the org. */
  defaultOn: boolean;
  /** Hide from the admin page (core features that aren't sold separately). */
  hidden?: boolean;
};

export const FEATURES: Record<OrgFeatureKey, FeatureDef> = {
  policy_hub: { label: "Policy & document hub", flag: "has_policy_module", defaultOn: false },
  survey_shield: {
    label: "SurveyShield (deficiencies & POCs)",
    flag: "has_survey_shield",
    legacyFlags: ["has_deficiency_module", "has_deficiencies"],
    defaultOn: false,
  },
  // These two were never enforced before, so they stay on unless explicitly turned off.
  ai_builder: { label: "AI competency builder", flag: "has_ai_builder", defaultOn: true },
  tracks: { label: "Career tracks", flag: "has_tracks", defaultOn: true },
  facilities: { label: "Facilities", flag: "has_facility_module", defaultOn: true, hidden: true },
};

export const FEATURE_KEYS = Object.keys(FEATURES) as OrgFeatureKey[];

export function resolveFeatures(
  flags: FeatureFlags | null | undefined,
  isDevOrg: boolean
): OrgFeatures {
  const out = {} as OrgFeatures;
  for (const key of FEATURE_KEYS) {
    const def = FEATURES[key];
    // Any name set to true wins, so nobody loses access because of an old flag name.
    const stored = [def.flag, ...(def.legacyFlags ?? [])]
      .map((name) => flags?.[name])
      .filter((v): v is boolean => typeof v === "boolean");
    out[key] = isDevOrg || (stored.length > 0 ? stored.includes(true) : def.defaultOn);
  }
  return out;
}

/** New feature_flags value with one feature set and its legacy names dropped. */
export function withFeature(
  flags: FeatureFlags | null | undefined,
  key: OrgFeatureKey,
  enabled: boolean
): FeatureFlags {
  const next: FeatureFlags = { ...(flags ?? {}) };
  for (const name of FEATURES[key].legacyFlags ?? []) delete next[name];
  next[FEATURES[key].flag] = enabled;
  return next;
}
