import CaptureModels
import Foundation

// The Settings screen: app version, engineer, active stand-ins, server URL (Debug builds only), log and crash info.

/// Log buffer and crash information, from CaptureCore's app log buffer and MetricKit (Agent A).
public protocol DiagnosticsSource: AnyObject {
    var bufferedLogLines: Int { get }
    var droppedLogLines: Int { get }
    /// When the last crash report arrived (ISO 8601), or nil.
    var lastCrashReportAt: String? { get }
}

public struct StandInRow: Equatable, Sendable, Identifiable {
    public var name: String
    public var replaces: String
    public var id: String { name }
}

public struct SettingsInfo: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }
    }

    public var rows: [Row]
    public var standins: [StandInRow]

    /// Every stand-in in use: those active in this build's contract, those the server reported, and the demo
    /// server's when it is selected.
    public static func activeStandins(server: ServerChoice, serverReported: [String]) -> [StandInRow] {
        var names = Set(StandIn.allCases.filter(\.activeInContract).map(\.rawValue))
        names.formUnion(serverReported)
        if server.isStandIn { names.formUnion(DemoServerAPI.standins); names.insert("demo_server") }
        return names.sorted().map { n in
            if n == "demo_server" {
                return StandInRow(name: n, replaces: "Our server (made-up projects on this device)")
            }
            return StandInRow(name: n, replaces: StandIn(rawValue: n)?.replaces ?? "Reported by the server")
        }
    }

    /// `v2CaptureEnabled`: the "3D scans and video (v2 test)" setting, shown as a row when given.
    public init(appVersion: String, appBuild: String, signedIn: SignedInEngineer?, isDebugBuild: Bool,
                diagnostics: DiagnosticsSource?, v2CaptureEnabled: Bool? = nil) {
        var r: [Row] = [Row(label: "App version", value: "\(appVersion) (\(appBuild))")]
        if let s = signedIn {
            r.append(Row(label: "Engineer", value: "\(s.engineer.name) (\(s.engineer.engineerID))"))
            r.append(Row(label: "Signed in", value: s.signedInAt))
            if isDebugBuild { r.append(Row(label: "Server", value: s.server.label)) }
        } else {
            r.append(Row(label: "Engineer", value: "Not signed in"))
        }
        if let d = diagnostics {
            r.append(Row(label: "Log lines waiting to send", value: "\(d.bufferedLogLines)"))
            if d.droppedLogLines > 0 { r.append(Row(label: "Log lines dropped (buffer full)", value: "\(d.droppedLogLines)")) }
            r.append(Row(label: "Last crash report", value: d.lastCrashReportAt ?? "None"))
        }
        if let on = v2CaptureEnabled { r.append(Row(label: V2Features.settingsRowLabel, value: on ? "On (test)" : "Off")) }
        rows = r
        standins = Self.activeStandins(server: signedIn?.server ?? .live(baseURL: ""),
                                       serverReported: signedIn?.serverStandins ?? [])
    }
}

/// The banner text shown on every screen while any stand-in is active.
public enum StandInBannerText {
    /// UX-S19: one short line; the full list is a tap away.
    public static func short(_ rows: [StandInRow], demoServer: Bool) -> String? {
        guard !rows.isEmpty else { return nil }
        return demoServer ? "Test build · demo server, made-up projects · tap for details"
                          : "Test build · \(rows.count) stand-in\(rows.count == 1 ? "" : "s") active · tap for details"
    }

    public static func text(_ rows: [StandInRow], demoServer: Bool) -> String? {
        guard !rows.isEmpty else { return nil }
        let lead = demoServer ? "STAND-IN: demo server, made-up projects." : "TEST BUILD: stand-ins active."
        return "\(lead) (\(rows.map(\.name).joined(separator: ", ")))"
    }
}

/// B2: when the last crash report arrived, kept in a small file so Settings can show it after a relaunch. MetricKit
/// delivers a crash report at a later launch; the time stored is when the crash diagnostics were collected (the
/// payload's end time), or when the report arrived if that is missing. Not package data.
public final class CrashReportStamp {
    public let url: URL
    public init(url: URL) { self.url = url }

    /// The last crash report time (ISO 8601 UTC), or nil if none was ever recorded.
    public var lastAt: String? {
        guard let d = try? Data(contentsOf: url), let s = String(data: d, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), Timestamps.date(s) != nil else { return nil }
        return s
    }

    /// Remember a crash report. An older time never replaces a newer one.
    public func record(_ date: Date) {
        let s = Timestamps.string(date)
        if let old = lastAt.flatMap(Timestamps.date), old >= date { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(s.utf8).write(to: url, options: .atomic)
    }
}
