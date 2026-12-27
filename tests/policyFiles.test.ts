import { test } from "node:test";
import assert from "node:assert/strict";
import { policyStoragePath, pathBelongsToOrg, sanitizeFileName } from "../lib/policyFiles";

const ORG = "11111111-1111-4111-8111-111111111111";

test("bare storage path is returned as-is", () => {
  assert.equal(policyStoragePath(`${ORG}/123_a.pdf`), `${ORG}/123_a.pdf`);
});

test("legacy public URL is converted to a path", () => {
  const url = `https://abc.supabase.co/storage/v1/object/public/policies/${ORG}/123_a.pdf`;
  assert.equal(policyStoragePath(url), `${ORG}/123_a.pdf`);
});

test("processing / empty / traversal / foreign hosts are rejected", () => {
  assert.equal(policyStoragePath("processing"), null);
  assert.equal(policyStoragePath(""), null);
  assert.equal(policyStoragePath(null), null);
  assert.equal(policyStoragePath(`${ORG}/../other/x.pdf`), null);
  assert.equal(policyStoragePath("https://evil.example/some/other/file.pdf"), null);
});

test("pathBelongsToOrg only matches the org's own folder", () => {
  assert.equal(pathBelongsToOrg(`${ORG}/a.pdf`, ORG), true);
  assert.equal(pathBelongsToOrg(`22222222-2222-4222-8222-222222222222/a.pdf`, ORG), false);
  assert.equal(pathBelongsToOrg(`${ORG}evil/a.pdf`, ORG), false);
});

test("sanitizeFileName strips path characters", () => {
  const out = sanitizeFileName("../../my file (1).pdf");
  assert.ok(!out.includes("/") && !out.includes(".."));
  assert.ok(out.endsWith(".pdf"));
  // a stored name must survive the read-back traversal check
  assert.notEqual(policyStoragePath(`${ORG}/1_${sanitizeFileName("Policy v1..2.pdf")}`), null);
});

test("isUuid", async () => {
  // serverAuth builds a Supabase admin client on import; give it dummy config.
  process.env.NEXT_PUBLIC_SUPABASE_URL ||= "https://placeholder.supabase.co";
  process.env.SUPABASE_SERVICE_ROLE_KEY ||= "placeholder";
  const { isUuid } = await import("../lib/serverAuth");
  assert.equal(isUuid(ORG), true);
  assert.equal(isUuid("nope"), false);
  assert.equal(isUuid(undefined), false);
});
