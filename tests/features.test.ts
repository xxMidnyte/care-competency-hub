import { test } from "node:test";
import assert from "node:assert/strict";
import { FEATURE_KEYS, resolveFeatures, withFeature } from "../lib/features";

test("no stored flags: paid modules off, previously ungated ones stay on", () => {
  for (const flags of [null, undefined, {}]) {
    assert.deepEqual(resolveFeatures(flags, false), {
      policy_hub: false,
      survey_shield: false,
      ai_builder: true,
      tracks: true,
      facilities: true,
    });
  }
});

test("dev orgs have everything, even when flags say off", () => {
  const f = resolveFeatures({ has_policy_module: false, has_tracks: false }, true);
  assert.ok(FEATURE_KEYS.every((k) => f[k]));
});

test("explicit false turns a default-on feature off", () => {
  assert.equal(resolveFeatures({ has_ai_builder: false }, false).ai_builder, false);
});

test("either old deficiency flag still grants SurveyShield", () => {
  assert.equal(resolveFeatures({ has_deficiency_module: true }, false).survey_shield, true);
  assert.equal(resolveFeatures({ has_deficiencies: true, has_survey_shield: false }, false).survey_shield, true);
});

test("switching off beats leftover legacy flags and keeps unrelated ones", () => {
  const before = { has_deficiency_module: true, has_policy_module: true, custom: true };
  const next = withFeature(before, "survey_shield", false);
  assert.equal(resolveFeatures(next, false).survey_shield, false);
  assert.deepEqual(next, { has_policy_module: true, custom: true, has_survey_shield: false });
  assert.equal(before.has_deficiency_module, true); // input not mutated
});
