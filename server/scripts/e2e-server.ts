// Test helper (never deployed): the real app with every stand-in, an in-memory state store and the local stand-in
// bucket in the folder given as the first argument, on 127.0.0.1 at a free port. Prints "PORT <n>" on stdout when
// ready and exits when stdin closes, so a test in another language (the Swift end-to-end upload test) can drive the
// real endpoints. Test config only: made-up engineers, fixed dev sign-in code 246810, nothing secret.
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { createApp } from "../src/app.js";
import type { ChecklistProvider, ChecklistResponseBody } from "../src/checklistProvider.js";
import { systemClock } from "../src/clock.js";
import { testConfig } from "../src/config.js";
import { StandInHub, StandInHubAuth } from "../src/hub/standin.js";
import { setLogSink } from "../src/log.js";
import { LogAlertSink } from "../src/monitor/alerts.js";
import { LocalFolderStorage } from "../src/storage/local.js";
import { MemoryStore } from "../src/store.js";

const bucketDir = process.argv[2];
if (!bucketDir) {
  process.stderr.write("usage: e2e-server.ts <bucket folder>\n");
  process.exit(2);
}
// Log lines go to stderr (the test reads only the PORT line from stdout).
setLogSink((l) => process.stderr.write(l + "\n"));

const checklist: ChecklistProvider = {
  async build(projectNumber, jobType): Promise<ChecklistResponseBody> {
    return { project_number: projectNumber, job_type: jobType, standard_list_version: "test-1", items: [], questions: null,
      question_set_id: null, fable: { status: "standin", schema_version: null, error_code: null } };
  },
};

const server = createServer();
server.listen(0, "127.0.0.1", () => {
  const port = (server.address() as AddressInfo).port;
  const base = `http://127.0.0.1:${port}`;
  const config = testConfig({ publicBaseUrl: base, localBucketDir: bucketDir, maxFileBytes: 1024 ** 3 });
  const storage = new LocalFolderStorage(bucketDir, base, config.sessionSecret, systemClock, config.maxFileBytes,
    config.resumableSessionTtlSec);
  const created = createApp({
    config, clock: systemClock, store: new MemoryStore(), storage, checklist,
    hubAuth: new StandInHubAuth(config.devSigninCode, config.engineers), hub: new StandInHub(), alertSink: new LogAlertSink(),
  });
  server.on("request", created.app);
  process.stdout.write(`PORT ${port}\n`);
});
process.stdin.on("end", () => process.exit(0));
process.stdin.resume();
