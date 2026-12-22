import CaptureModels
import Foundation

// V-A10: the v2 visit step "3D scans and video" without UI (docs/V2_IMPLEMENTATION_BRIEF.md §5.1), the v2 setting
// (D-29) and the cellular-video prompt (§5.5). Screens (Agent B) show these strings exactly; Talha's device test
// steps name them. Nothing here has run on a device: NEEDS DEVICE TEST through the app.

/// The v2 capture switch (D-29). Off by default in every build since v2 was merged onto main (D-V2M-2): the app
/// behaves exactly as before v2 until the engineer turns "3D scans and video" on in Settings.
public enum V2Features {
    /// D-SPEC-2: on by default in Debug builds (Xcode runs and Expo "preview" builds, which use Debug) so Talha's phone
    /// test covers v2; off in Release builds (TestFlight, App Store) until the v2 device tests pass. An engineer's own
    /// choice in Settings always wins over the default.
    public static func enabledByDefault(debugBuild: Bool) -> Bool { debugBuild ? true : releaseEnabledByDefault }
    /// Release default. Flip to true only when docs/DEVICE_TEST.md V-T00 to V-T14 pass on a device (D-SPEC-2).
    public static let releaseEnabledByDefault = false
    /// UserDefaults key the app stores `V2Settings.captureEnabled` under.
    public static let userDefaultsKey = "v2CaptureEnabled"
    /// The Settings toggle.
    public static let toggleTitle = "3D scans and video"
    /// The row in `SettingsInfo`.
    public static let settingsRowLabel = "3D scans and video"
}

public struct V2Settings: Codable, Equatable, Sendable {
    public var captureEnabled: Bool
    public init(captureEnabled: Bool = V2Features.releaseEnabledByDefault) { self.captureEnabled = captureEnabled }
}

/// The step "3D scans and video", built from the draft.
public struct Scans3DStepModel: Equatable, Sendable {
    public struct MeshRow: Equatable, Sendable, Identifiable {
        public var id: String
        /// "MESH-1 · Exterior · 6 min"
        public var title: String
        /// "Placed in building" or "Not placed: <reason>"
        public var placement: String
        /// Show "Place in building": the scan's frame exists and is not tied yet.
        public var canPlace: Bool
        public var kind: MeshKind
        public var scanFrameID: String?
    }
    public struct VideoRow: Equatable, Sendable, Identifiable {
        public var id: String
        /// "VID-1 · 1 min 12 s · 1920 x 1440, 30 fps"
        public var title: String
        /// "Part 2 of VID-1" for a continued segment, else nil.
        public var part: String?
        public var placement: String
        public var canPlace: Bool
        public var scanFrameID: String?
    }

    public static let meshSectionTitle = "Mesh scans"
    public static let videoSectionTitle = "Video"
    public static let recordVideoButton = "Record video"
    public static let placeButton = "Place in building"
    public static let placedText = "Placed in building"
    public static let unsupportedText = "This iPad can't make 3D scans or video with position (it needs LiDAR)."

    public var meshRows: [MeshRow]
    public var videoRows: [VideoRow]
    /// Start buttons in this order: exterior, attic, crawl space, other. Empty when the iPad can't scan.
    public var startButtons: [MeshKind]
    /// False on an iPad without LiDAR / scene reconstruction: show `unsupportedText` and no buttons.
    public var supported: Bool

    public init(draft d: VisitDraft, supported: Bool = true) {
        let frames = Dictionary((d.scanFrames?.frames ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func placement(_ frameID: String?, _ reasons: [String: String]) -> (String, Bool) {
            guard let f = frameID else { return ("Not placed: \(reasons["scan_frame_id"] ?? "no scan frame")", false) }
            guard let frame = frames[f] else { return ("Not placed: scan frame \(f) is missing", false) }
            if frame.toBuilding != nil { return (Self.placedText, false) }
            return ("Not placed: \(frame.nullReasons["to_building"] ?? "not tied to the building yet")", true)
        }
        meshRows = d.meshes.map { m in
            let (text, can) = placement(m.scanFrameID, m.nullReasons)
            let mins = Self.seconds(from: m.startedAt, to: m.endedAt).map { " · " + Self.minutesText($0) } ?? ""
            return MeshRow(id: m.id, title: "\(m.id) · \(Self.kindLabel(m.kind))\(mins)", placement: text, canPlace: can,
                           kind: m.kind, scanFrameID: m.scanFrameID)
        }
        let byID = Dictionary(d.videos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        videoRows = d.videos.map { v in
            let (text, can) = placement(v.scanFrameID, v.nullReasons)
            // Follow continues_video_id back to the first segment: "Part n of VID-1".
            var first = v.id, n = 1, seen: Set<String> = [v.id]
            var cur = v
            while let prev = cur.continuesVideoID, let p = byID[prev], !seen.contains(prev) {
                seen.insert(prev); first = prev; n += 1; cur = p
            }
            let format = Self.formatText(width: v.widthPx, height: v.heightPx, fps: v.fpsNominal)
            return VideoRow(id: v.id, title: "\(v.id) · \(Self.durationText(v.durationS)) · \(format)",
                            part: n > 1 ? "Part \(n) of \(first)" : nil, placement: text, canPlace: can,
                            scanFrameID: v.scanFrameID)
        }
        self.supported = supported
        startButtons = supported ? [.exterior, .attic, .crawlspace, .other] : []
    }

    public static func kindLabel(_ k: MeshKind) -> String {
        switch k {
        case .exterior: return "Exterior"
        case .attic: return "Attic"
        case .crawlspace: return "Crawl space"
        case .other: return "Other area"
        }
    }

    /// "Scan exterior", "Scan attic", "Scan crawl space", "Scan other area".
    public static func startButtonTitle(_ k: MeshKind) -> String { "Scan \(kindLabel(k).lowercased())" }

    /// "Mesh scan: Exterior" ...
    public static func screenTitle(_ k: MeshKind) -> String { "Mesh scan: \(kindLabel(k))" }

    /// "1920 x 1440, 30 fps" (same words as VideoFormatChooser.describe; never claims 4K below 3840 wide).
    public static func formatText(width: Int, height: Int, fps: Double) -> String {
        let f = fps.rounded() == fps ? String(Int(fps)) : String(format: "%.1f", fps)
        return "\(width) x \(height), \(f) fps"
    }

    /// "1 min 12 s", "45 s".
    public static func durationText(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s < 60 ? "\(s) s" : (s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s")
    }

    /// "6 min" (rounded), "40 s" under a minute.
    public static func minutesText(_ seconds: Double) -> String {
        seconds < 60 ? "\(max(0, Int(seconds.rounded()))) s" : "\(Int((seconds / 60).rounded())) min"
    }

    static func seconds(from a: String, to b: String) -> Double? {
        guard let x = Timestamps.date(a), let y = Timestamps.date(b), y >= x else { return nil }
        return y.timeIntervalSince(x)
    }
}

/// "Upload video on cellular" (visit list): the button, the confirmation and the status suffix.
public enum CellularVideo {
    public static let waitingSuffix = " · video waits for Wi-Fi"
    public static let buttonTitle = "Upload video on cellular"
    public static let sendNow = "Send now"
    public static let waitForWiFi = "Wait for Wi-Fi"

    /// "Send 1.2 GB of video over cellular? This may use your data plan." (decimal GB; MB under 1 GB).
    public static func confirmMessage(bytes: Int64) -> String {
        "Send \(sizeText(bytes)) of video over cellular? This may use your data plan."
    }

    public static func sizeText(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        return "\(max(1, Int((Double(bytes) / 1_000_000).rounded()))) MB"
    }
}
