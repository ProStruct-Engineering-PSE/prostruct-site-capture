import assert from "node:assert/strict";
import { test } from "node:test";
import { AppError } from "../src/errors.js";
import { log, scrub, setLogSink } from "../src/log.js";
import { activeStandIns, assertNoStandInsInProduction } from "../src/standins.js";

test("error codes come from the contract", () => {
  const e = new AppError("AUTH_SESSION_EXPIRED");
  assert.equal(e.http, 401);
  assert.equal(e.retry, "user");
  assert.throws(() => new AppError("NOT_A_CODE"));
});

test("logger refuses unknown events and scrubs private fields", () => {
  const lines: string[] = [];
  setLogSink((l) => lines.push(l));
  log("info", "upload.file_done", { visit_id: "V20261218-K7Q2M9XA" }, {
    gps: { lat: 1, lon: 2 }, address: "100 Example St", transcript: "secret words", note: "call 555-123-4567 or a@b.com",
    token: "abc",
  });
  const entry = JSON.parse(lines[0]);
  assert.equal(entry.event, "upload.file_done");
  assert.equal(entry.visit_id, "V20261218-K7Q2M9XA");
  for (const k of ["gps", "address", "transcript", "token"]) assert.equal(entry[k], undefined, k);
  assert.equal(entry.note, "call [phone] or [email]");
  assert.throws(() => log("info", "made.up_event"));
});

test("scrub works at any depth", () => {
  assert.deepEqual(scrub({ a: [{ email: "x@y.com", ok: 1 }] }), { a: [{ ok: 1 }] });
});

test("production refuses to start with stand-ins", () => {
  assert.ok(activeStandIns().length > 0);
  assert.throws(() => assertNoStandInsInProduction({ NODE_ENV: "production" }));
  assert.doesNotThrow(() => assertNoStandInsInProduction({ NODE_ENV: "development" }));
});
