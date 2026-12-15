#!/usr/bin/env python3
"""Generate CaptureModels/Generated/*.swift from contracts/*.json (errors, log events, stand-ins).

    python3 tools/contracts/gen_swift.py          # write
    python3 tools/contracts/gen_swift.py --check  # exit 1 if out of date (make test)
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
C = ROOT / "contracts"
OUT = ROOT / "ios/Packages/CaptureKit/Sources/CaptureModels/Generated"
HEAD = "// GENERATED from contracts/ by tools/contracts/gen_swift.py. Do not edit; change the contract instead.\n\n"


def camel(s):
    parts = re.split(r"[_.]", s.lower())
    return parts[0] + "".join(p.title() for p in parts[1:])


def q(s):
    return json.dumps(s, ensure_ascii=False)


def errors():
    codes = json.loads((C / "errors.json").read_text())["codes"]
    lines = [HEAD + "import Foundation\n",
             "/// Error codes shared by app and server (contracts/errors.json).",
             "public enum ErrorCode: String, CaseIterable, Codable, Sendable {"]
    lines += [f"    case {camel(k)} = {q(k)}" for k in codes]
    lines += ["", "    public enum Retry: String, Sendable { case auto, user, never }",
              "    public enum Alert: String, Sendable { case none, talha, talhaAndUtsav = \"talha+utsav\" }", "",
              "    /// What the engineer sees. Empty = handled silently.",
              "    public var userMessage: String {", "        switch self {"]
    lines += [f"        case .{camel(k)}: return {q(v['user_message'])}" for k, v in codes.items()]
    lines += ["        }", "    }", "", "    public var retry: Retry {", "        switch self {"]
    lines += [f"        case .{camel(k)}: return .{v['retry']}" for k, v in codes.items()]
    lines += ["        }", "    }", "", "    public var alert: Alert {", "        switch self {"]
    lines += [f"        case .{camel(k)}: return .{'talhaAndUtsav' if v['alert'] == 'talha+utsav' else v['alert']}"
              for k, v in codes.items()]
    lines += ["        }", "    }", "", "    /// HTTP status the server uses (0 = app-only).",
              "    public var http: Int {", "        switch self {"]
    lines += [f"        case .{camel(k)}: return {v['http']}" for k, v in codes.items()]
    lines += ["        }", "    }", "}", ""]
    return "\n".join(lines)


def events():
    ev = json.loads((C / "log-events.json").read_text())
    lines = [HEAD + "import Foundation\n", "/// Fixed log event names (contracts/log-events.json).",
             "public enum LogEvent: String, CaseIterable, Codable, Sendable {"]
    lines += [f"    case {camel(e)} = {q(e)}" for e in ev["events"]]
    lines += ["}", "", "public enum LogPolicy {", "    /// Field names that must never appear in a log entry.",
              "    public static let neverLogFields: Set<String> = [" + ", ".join(q(x) for x in ev["never_log_fields"])
              + "]", "    public static let contextFields: [String] = ["
              + ", ".join(q(x) for x in ev["context_fields"]) + "]", "}", ""]
    return "\n".join(lines)


def standins():
    st = json.loads((C / "standins.json").read_text())["standins"]
    lines = [HEAD + "import Foundation\n", "/// Stand-ins: placeholders for things we don't have yet (contracts/standins.json).",
             "/// `activeInContract` is the repo-wide state; the app's Release build fails while any is true.",
             "public enum StandIn: String, CaseIterable, Codable, Sendable {"]
    lines += [f"    case {camel(s['name'])} = {q(s['name'])}" for s in st]
    lines += ["", "    public var replaces: String {", "        switch self {"]
    lines += [f"        case .{camel(s['name'])}: return {q(s['replaces'])}" for s in st]
    lines += ["        }", "    }", "", "    public var provider: String {", "        switch self {"]
    lines += [f"        case .{camel(s['name'])}: return {q(s['provider'])}" for s in st]
    lines += ["        }", "    }", "", "    public var activeInContract: Bool {", "        switch self {"]
    lines += [f"        case .{camel(s['name'])}: return {'true' if s['active'] else 'false'}" for s in st]
    lines += ["        }", "    }", "", "    public static var anyActive: Bool { allCases.contains { $0.activeInContract } }",
              "}", ""]
    return "\n".join(lines)


def main():
    files = {"ErrorCodes.swift": errors(), "LogEvents.swift": events(), "StandIns.swift": standins()}
    if "--check" in sys.argv:
        stale = [n for n, t in files.items() if not (OUT / n).exists() or (OUT / n).read_text() != t]
        if stale:
            print("generated Swift out of date, run tools/contracts/gen_swift.py:", ", ".join(stale))
            sys.exit(1)
        print("generated Swift up to date")
        return
    OUT.mkdir(parents=True, exist_ok=True)
    for n, t in files.items():
        (OUT / n).write_text(t)
    print("wrote", ", ".join(files))


if __name__ == "__main__":
    main()
