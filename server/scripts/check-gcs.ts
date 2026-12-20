// npm run check:gcs — our package bucket, read-only. Uses the same adapter as the server (GcsStorage).
//   1. Lists at most one object under _ready-check/ (what /ready does; needs Storage Object Viewer).
//   2. Signs a V4 PUT URL (Content-MD5 + x-goog-if-generation-match: 0) for a check object. The URL is NOT used.
//   3. Signs a V4 GET URL for an object that does not exist and GETs it: 404 = signature accepted and read allowed.
//   4. v2: starts a resumable session for a throwaway object name, asks its status (offset 0), then cancels it. No
//      bytes are sent, so no object is created (needs Storage Object Creator for the start).
// Nothing is written to the bucket.
import { Storage } from "@google-cloud/storage";
import { GcsStorage, READY_PREFIX } from "../src/storage/gcs.js";
import { done, errKind, fail, info, ok, requireSettings } from "./lib.js";

const C = "check:gcs";
const env = process.env;
requireSettings(C, env, ["CAPTURE_BUCKET"], env.STORAGE_MODE === "gcs" ? [] : ["STORAGE_MODE must be gcs"]);
const bucketName = env.CAPTURE_BUCKET!.trim();
const storage = new Storage(env.GCP_PROJECT_ID ? { projectId: env.GCP_PROJECT_ID.trim() } : {});
const gcs = new GcsStorage(storage.bucket(bucketName));
info(`bucket: ${bucketName}${env.GCP_PROJECT_ID ? ` (project ${env.GCP_PROJECT_ID})` : ""}; credentials: Application Default Credentials`);

try {
  await gcs.check();
  ok(`list under ${READY_PREFIX} works (Storage Object Viewer)`);
} catch (e) {
  fail(C, `cannot list the bucket: ${(e as Error).message} (wrong bucket, or the service account lacks Storage Object Viewer)`);
}

const stamp = Date.now();
const expires = new Date(stamp + 5 * 60_000);
try {
  const put = await gcs.signPut(`${READY_PREFIX}check-${stamp}.txt`, { contentType: "text/plain", md5Base64: "1B2M2Y8AsgTpgAmY7PhCfg==" }, expires);
  const signed = new URL(put.url).searchParams.get("X-Goog-SignedHeaders") ?? "";
  if (!signed.includes("content-md5") || !signed.includes("x-goog-if-generation-match")) fail(C, `PUT URL signs only: ${signed}`);
  ok(`V4 PUT URL signed (headers: ${signed}); not used`);
} catch (e) {
  fail(C, `cannot sign URLs: ${errKind(e)} (give the service account "Service Account Token Creator" on itself, docs/HANDOFF.md section 4)`);
}

try {
  const get = await gcs.signGet(`${READY_PREFIX}does-not-exist-${stamp}`, expires);
  const res = await fetch(get.url, { method: "GET", redirect: "error", signal: AbortSignal.timeout(15_000) });
  await res.arrayBuffer();
  if (res.status === 404) ok("V4 GET URL accepted by GCS (404 for the missing check object, as expected)");
  else if (res.status === 403) fail(C, "GCS refused the signed GET URL (403): signer or Storage Object Viewer missing");
  else fail(C, `unexpected answer to the signed GET URL: HTTP ${res.status}`);
} catch (e) {
  fail(C, `signed GET failed: ${errKind(e)}`);
}
try {
  const name = `${READY_PREFIX}resumable-check-${stamp}.bin`;
  const started = await gcs.startResumable(name, { contentType: "application/octet-stream", md5Base64: "1B2M2Y8AsgTpgAmY7PhCfg==", bytes: 262_144 });
  ok("v2 resumable session started (session URI not printed: it is a credential)");
  const st = await gcs.resumableState(started.sessionUrl, 262_144);
  if (st.state !== "active" || st.committedBytes !== 0) fail(C, `resumable status: expected active at 0, got ${st.state} at ${st.committedBytes}`);
  ok("v2 resumable status: active, offset 0");
  await gcs.cancelResumable(started.sessionUrl);
  const after = await gcs.resumableState(started.sessionUrl, 262_144);
  if (after.state !== "expired") fail(C, `resumable cancel: session still ${after.state}`);
  ok("v2 resumable session cancelled");
} catch (e) {
  fail(C, `resumable session check failed: ${errKind(e)} (the service account needs Storage Object Creator to start a session)`);
}
done(C);
