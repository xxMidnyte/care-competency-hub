import { test } from "node:test";
import assert from "node:assert/strict";
import { rateLimit } from "../lib/rateLimit";

test("allows up to the limit then returns 429", () => {
  const key = `t-${Math.random()}`;
  for (let i = 0; i < 3; i++) assert.equal(rateLimit(key, 3, 60_000), null);
  const blocked = rateLimit(key, 3, 60_000);
  assert.ok(blocked);
  assert.equal(blocked!.status, 429);
});

test("keys are independent", () => {
  const a = `a-${Math.random()}`;
  const b = `b-${Math.random()}`;
  rateLimit(a, 1, 60_000);
  assert.ok(rateLimit(a, 1, 60_000));
  assert.equal(rateLimit(b, 1, 60_000), null);
});
