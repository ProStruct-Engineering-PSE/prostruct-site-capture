// GcsStorage: never calls Google. V4 signing runs offline with a throwaway RSA key; the other calls use a fake bucket.
import assert from "node:assert/strict";
import { createHash, createVerify, generateKeyPairSync } from "node:crypto";
import { test } from "node:test";
import { Storage, type Bucket } from "@google-cloud/storage";
import { GcsStorage } from "../src/storage/gcs.js";
import { StorageUnavailableError } from "../src/storage/types.js";

test("V4 signed PUT URL signs content-md5, content-type, host and x-goog-if-generation-match (offline, throwaway key)", async () => {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const storage = new Storage({
    projectId: "made-up-project",
    credentials: { client_email: "made-up@made-up-project.iam.gserviceaccount.com", private_key: privateKey.export({ type: "pkcs8", format: "pem" }).toString() },
  });
  const gcs = new GcsStorage(storage.bucket("prostruct-site-capture-dev"));
  const expires = new Date(Date.now() + 15 * 60_000);
  const md5 = "1B2M2Y8AsgTpgAmY7PhCfg==";
  const signed = await gcs.signPut("0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg", { contentType: "image/jpeg", md5Base64: md5 }, expires);
  const u = new URL(signed.url);
  assert.equal(u.host, "storage.googleapis.com");
  assert.equal(u.pathname, "/prostruct-site-capture-dev/0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg");
  assert.equal(u.searchParams.get("X-Goog-Algorithm"), "GOOG4-RSA-SHA256");
  assert.equal(u.searchParams.get("X-Goog-Expires"), "900");
  assert.equal(u.searchParams.get("X-Goog-SignedHeaders"), "content-md5;content-type;host;x-goog-if-generation-match");
  assert.match(u.searchParams.get("X-Goog-Signature") ?? "", /^[0-9a-f]{512}$/);
  assert.deepEqual(signed.headers, { "Content-Type": "image/jpeg", "Content-MD5": md5, "x-goog-if-generation-match": "0" });
  assert.equal(signed.expires_at, expires.toISOString());

  // Rebuild GCS's V4 string-to-sign with the header values the app will send and check the RSA signature:
  // proves the generation-match value "0" and the MD5 are part of what GCS will verify.
  const enc = (v: string) => encodeURIComponent(v).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
  const query = [...u.searchParams.entries()]
    .filter(([k]) => k !== "X-Goog-Signature")
    .sort(([a], [b]) => (a < b ? -1 : 1))
    .map(([k, v]) => `${enc(k)}=${enc(v)}`)
    .join("&");
  const canonical = [
    "PUT",
    u.pathname,
    query,
    `content-md5:${md5}\ncontent-type:image/jpeg\nhost:storage.googleapis.com\nx-goog-if-generation-match:0\n`,
    "content-md5;content-type;host;x-goog-if-generation-match",
    "UNSIGNED-PAYLOAD",
  ].join("\n");
  const date = u.searchParams.get("X-Goog-Date")!;
  const scope = u.searchParams.get("X-Goog-Credential")!.split("/").slice(1).join("/");
  const toSign = ["GOOG4-RSA-SHA256", date, scope, createHash("sha256").update(canonical).digest("hex")].join("\n");
  const verify = (s: string) => createVerify("RSA-SHA256").update(s).verify(publicKey, Buffer.from(u.searchParams.get("X-Goog-Signature")!, "hex"));
  assert.ok(verify(toSign), "signature covers the headers the app sends");
  assert.ok(!verify(toSign.replace(createHash("sha256").update(canonical).digest("hex"), createHash("sha256").update(canonical.replace("x-goog-if-generation-match:0", "x-goog-if-generation-match:1")).digest("hex"))), "a different generation-match value would not verify");
});

/** Minimal fake of the bits of Bucket/File that GcsStorage uses. */
function fakeBucket() {
  const objects = new Map<string, { body: Buffer; md5: string }>();
  const calls: { op: string; name: string; opts?: unknown }[] = [];
  const err = (code: number) => Object.assign(new Error(`HTTP ${code}`), { code });
  const bucket = {
    file(name: string) {
      return {
        async getMetadata() {
          calls.push({ op: "getMetadata", name });
          const o = objects.get(name);
          if (!o) throw err(404);
          return [{ size: String(o.body.length), md5Hash: o.md5 }];
        },
        async save(body: Buffer, opts: unknown) {
          calls.push({ op: "save", name, opts });
          if (objects.has(name)) throw err(412);
          objects.set(name, { body, md5: "md5-of-" + body.length });
        },
        async download() {
          const o = objects.get(name);
          if (!o) throw err(404);
          return [o.body];
        },
      };
    },
    async getFiles(q: { prefix: string }) {
      calls.push({ op: "getFiles", name: q.prefix });
      return [[...objects.entries()].filter(([n]) => n.startsWith(q.prefix)).map(([n, o]) => ({ name: n, metadata: { size: String(o.body.length), md5Hash: o.md5 } }))];
    },
  };
  return { bucket: bucket as unknown as Bucket, objects, calls, broken: () => Object.assign(bucket, { async getFiles() { throw err(503); } }) };
}

test("createIfAbsent uses ifGenerationMatch 0 and reports 'exists' on 412; stat/list/read map metadata; 404 -> null", async () => {
  const f = fakeBucket();
  const gcs = new GcsStorage(f.bucket);
  assert.equal(await gcs.createIfAbsent("p/v/manifest.json", Buffer.from("{}"), "application/json"), "created");
  assert.equal(await gcs.createIfAbsent("p/v/manifest.json", Buffer.from("{ }"), "application/json"), "exists");
  assert.deepEqual(f.calls[0].opts, { contentType: "application/json", resumable: false, validation: "md5", preconditionOpts: { ifGenerationMatch: 0 } });
  assert.deepEqual(await gcs.stat("p/v/manifest.json"), { name: "p/v/manifest.json", bytes: 2, md5_base64: "md5-of-2" });
  assert.equal(await gcs.stat("p/v/none"), null);
  assert.deepEqual((await gcs.list("p/v/")).map((o) => o.name), ["p/v/manifest.json"]);
  assert.deepEqual(await gcs.read("p/v/manifest.json"), Buffer.from("{}"));
  assert.equal(await gcs.read("p/v/none"), null);
  f.broken();
  await assert.rejects(gcs.list("p/"), StorageUnavailableError);
});

test("v2 resumable: createResumableUpload with contentType, md5Hash and ifGenerationMatch 0; status PUT and cancel DELETE through an injected fetch", async () => {
  const uri = "https://storage.googleapis.com/upload/storage/v1/b/made-up-bucket/o?uploadType=resumable&upload_id=MADEUP";
  const starts: { name: string; opts: unknown }[] = [];
  const bucket = {
    file(name: string) {
      return {
        async createResumableUpload(opts: unknown) {
          starts.push({ name, opts });
          if (name.endsWith("broken.mov")) throw Object.assign(new Error("HTTP 503"), { code: 503 });
          if (name.endsWith("odd.mov")) return ["https://elsewhere.example/upload"];
          return [uri];
        },
      };
    },
    async getFiles() {
      return [[]];
    },
  } as unknown as Bucket;
  const calls: { url: string; method: string; headers: Record<string, string> }[] = [];
  let answer: { status: number; headers?: Record<string, string> } = { status: 308 };
  const fakeFetch = (async (url: string | URL, init?: RequestInit) => {
    calls.push({ url: String(url), method: String(init?.method), headers: (init?.headers ?? {}) as Record<string, string> });
    if (answer.status < 0) throw new TypeError("fetch failed");
    return new Response(null, { status: answer.status, headers: answer.headers });
  }) as unknown as typeof fetch;
  const { FakeClock } = await import("../src/clock.js");
  const clock = new FakeClock("2026-12-18T19:00:00Z");
  const gcs = new GcsStorage(bucket, { fetch: fakeFetch, clock, sessionTtlSec: 6 * 86_400 });

  const started = await gcs.startResumable("0000000001/V20261219-ABCDEFGH/video/VID-1.mov", { contentType: "video/quicktime", md5Base64: "1B2M2Y8AsgTpgAmY7PhCfg==", bytes: 100 });
  assert.equal(started.sessionUrl, uri);
  assert.equal(started.expiresAt, "2026-12-24T19:00:00.000Z");
  assert.deepEqual(starts[0].opts, { metadata: { contentType: "video/quicktime", md5Hash: "1B2M2Y8AsgTpgAmY7PhCfg==" }, preconditionOpts: { ifGenerationMatch: 0 } });
  await assert.rejects(gcs.startResumable("p/v/broken.mov", { contentType: "video/quicktime", md5Base64: "x", bytes: 1 }), StorageUnavailableError);
  await assert.rejects(gcs.startResumable("p/v/odd.mov", { contentType: "video/quicktime", md5Base64: "x", bytes: 1 }), StorageUnavailableError);
  await assert.rejects(gcs.startResumable("../bad", { contentType: "video/quicktime", md5Base64: "x", bytes: 1 }));

  // Status: PUT with "bytes */N" and no body. 308 + Range → committed; no Range → 0; 200/201 complete; 404/410 expired.
  answer = { status: 308, headers: { Range: "bytes=0-262143" } };
  assert.deepEqual(await gcs.resumableState(uri, 1_000_000), { state: "active", committedBytes: 262_144 });
  assert.equal(calls[0].method, "PUT");
  assert.equal(calls[0].url, uri);
  assert.equal(calls[0].headers["Content-Range"], "bytes */1000000");
  answer = { status: 308 };
  assert.deepEqual(await gcs.resumableState(uri, 10), { state: "active", committedBytes: 0 });
  answer = { status: 200 };
  assert.deepEqual(await gcs.resumableState(uri, 10), { state: "complete", committedBytes: 10 });
  answer = { status: 201 };
  assert.equal((await gcs.resumableState(uri, 10)).state, "complete");
  for (const status of [404, 410]) {
    answer = { status };
    assert.deepEqual(await gcs.resumableState(uri, 10), { state: "expired", committedBytes: 0 });
  }
  answer = { status: 503 };
  await assert.rejects(gcs.resumableState(uri, 10), StorageUnavailableError);
  answer = { status: -1 };
  await assert.rejects(gcs.resumableState(uri, 10), StorageUnavailableError);
  // Never calls an address that is not GCS's upload endpoint.
  const before = calls.length;
  assert.deepEqual(await gcs.resumableState("https://elsewhere.example/x", 10), { state: "expired", committedBytes: 0 });
  await gcs.cancelResumable("http://169.254.169.254/latest");
  assert.equal(calls.length, before);

  // Cancel: DELETE; GCS answers 499 when cancelled, 404/410 when gone (both fine); 5xx is an error.
  for (const status of [499, 404, 410, 204]) {
    answer = { status };
    await gcs.cancelResumable(uri);
  }
  assert.equal(calls.at(-1)!.method, "DELETE");
  answer = { status: 503 };
  await assert.rejects(gcs.cancelResumable(uri), StorageUnavailableError);
});
