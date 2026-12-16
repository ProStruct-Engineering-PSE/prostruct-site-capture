// B5: liveness (/health) and readiness (/ready) probes, and the local stand-in's signed GET URLs.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { LocalFolderStorage } from "../src/storage/local.js";
import { StorageUnavailableError, type StorageBackend } from "../src/storage/types.js";
import { harness } from "./helpers.js";

test("/health and /v1/health: liveness with version and stand-ins, no session needed", async () => {
  const h = await harness();
  try {
    for (const p of ["/health", "/v1/health"]) {
      const r = await h.req("GET", p);
      assert.equal(r.status, 200);
      assert.equal(r.json.ok, true);
      assert.ok(r.json.standins_active.includes("storage_bucket"));
    }
  } finally {
    await h.close();
  }
});

test("/ready: 200 with storage ok and stand-ins reported; 503 'unavailable' (no internals) when storage fails", async () => {
  let broken = false;
  const h = await harness({
    storage: (base, { clock, bucketDir, config }) => {
      const local = new LocalFolderStorage(bucketDir, base, config.sessionSecret, clock, config.maxFileBytes);
      const wrapped: StorageBackend = Object.create(local);
      wrapped.check = async () => {
        if (broken) throw new StorageUnavailableError("check: secret internal detail /var/x");
        return local.check();
      };
      return wrapped;
    },
  });
  try {
    for (const p of ["/ready", "/v1/ready"]) {
      const r = await h.req("GET", p);
      assert.equal(r.status, 200, JSON.stringify(r.json));
      assert.equal(r.json.ready, true);
      assert.deepEqual(r.json.checks, { config: "ok", storage: "ok" });
      assert.equal(r.json.storage_mode, "local");
      assert.ok(Array.isArray(r.json.standins_active) && r.json.standins_active.length > 0);
    }
    broken = true;
    // Cached for 10 s: still ready until the cache runs out.
    assert.equal((await h.req("GET", "/ready")).status, 200);
    h.clock.advance(11_000);
    const bad = await h.req("GET", "/ready");
    assert.equal(bad.status, 503);
    assert.equal(bad.json.ready, false);
    assert.equal(bad.json.checks.storage, "unavailable");
    assert.ok(!JSON.stringify(bad.json).includes("secret internal"), "no internal error text in the response");
    // Logged once when it turns bad, not on every probe.
    h.clock.advance(11_000);
    await h.req("GET", "/ready");
    assert.equal(h.logs.events("server.error").filter((l) => l.where === "ready.storage").length, 1);
    broken = false;
    h.clock.advance(11_000);
    assert.equal((await h.req("GET", "/ready")).status, 200);
  } finally {
    await h.close();
  }
});

test("local stand-in: signed GET serves the object; wrong signature 403, expired 400, missing 404, ../ refused", async () => {
  const h = await harness();
  try {
    const body = Buffer.from("hello package");
    assert.equal(await h.storage.createIfAbsent("0000000001/V20261219-GETAAAA1/notes/a.txt", body, "text/plain"), "created");
    const exp = new Date(h.clock.now().getTime() + 900_000);
    const g = await h.storage.signGet("0000000001/V20261219-GETAAAA1/notes/a.txt", exp);
    const ok = await fetch(g.url);
    assert.equal(ok.status, 200);
    assert.deepEqual(Buffer.from(await ok.arrayBuffer()), body);
    const forged = await fetch(g.url.replace(/X-Signature=[^&]+/, "X-Signature=" + createHash("sha256").update("x").digest("base64url")));
    await forged.text();
    assert.equal(forged.status, 403);
    // A GET signature is not a PUT signature.
    const put = await fetch(g.url, { method: "PUT", headers: { "content-type": "text/plain", "content-md5": createHash("md5").update(body).digest("base64"), "x-goog-if-generation-match": "0" }, body });
    await put.text();
    assert.equal(put.status, 403);
    const missing = await h.storage.signGet("0000000001/V20261219-GETAAAA1/notes/none.txt", exp);
    const m = await fetch(missing.url);
    await m.text();
    assert.equal(m.status, 404);
    await assert.rejects(h.storage.signGet("0000000001/../x", exp));
    h.clock.advance(901_000);
    const late = await fetch(g.url);
    await late.text();
    assert.equal(late.status, 400);
  } finally {
    await h.close();
  }
});
