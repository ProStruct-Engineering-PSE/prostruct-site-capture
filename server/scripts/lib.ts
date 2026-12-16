// Shared bits for the connection checks (npm run check:*). Each check refuses to run without its settings, prints
// plain lines (never a secret, token, address or name) and exits 0 = ok, 1 = check failed, 2 = settings missing.
export function requireSettings(check: string, env: NodeJS.ProcessEnv, names: string[], extra: string[] = []): void {
  const missing = [...names.filter((n) => !(env[n] ?? "").trim()).map((n) => `${n} is not set`), ...extra];
  if (missing.length) {
    process.stderr.write(`${check}: refusing to run. Settings needed (docs/HANDOFF.md section 6):\n${missing.map((m) => `  - ${m}`).join("\n")}\n`);
    process.exit(2);
  }
}

export function ok(line: string): void {
  process.stdout.write(`  ok    ${line}\n`);
}
export function info(line: string): void {
  process.stdout.write(`  info  ${line}\n`);
}
export function fail(check: string, line: string): never {
  process.stderr.write(`  FAIL  ${line}\n${check}: FAILED\n`);
  process.exit(1);
}
export function done(check: string): void {
  process.stdout.write(`${check}: PASSED\n`);
}

/** Error name/code only: messages from SDKs can carry URLs with signatures or account details. */
export function errKind(e: unknown): string {
  const code = (e as { code?: unknown })?.code;
  return `${(e as Error)?.name ?? "Error"}${code !== undefined ? ` (${String(code).slice(0, 40)})` : ""}`;
}
