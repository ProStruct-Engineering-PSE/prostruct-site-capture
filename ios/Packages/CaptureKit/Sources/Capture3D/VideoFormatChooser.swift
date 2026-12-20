import CaptureModels
import Foundation

// V-02 format choice (docs/V2_ARCHITECTURE.md §6.1, conflict C-13): prefer the 4K format ARKit recommends at 30 fps,
// else the largest at 30 fps, else the largest at any rate. The record stores what the finished file really has;
// "4K" is never claimed. Bit rates are initial picks, NEEDS DEVICE TEST.

/// One of ARKit's offered video formats (`ARConfiguration.VideoFormat`), as plain numbers.
public struct VideoFormatOption: Codable, Equatable, Sendable {
    public var widthPx: Int
    public var heightPx: Int
    public var fps: Double
    public init(widthPx: Int, heightPx: Int, fps: Double) { self.widthPx = widthPx; self.heightPx = heightPx; self.fps = fps }
    enum CodingKeys: String, CodingKey { case widthPx = "width_px", heightPx = "height_px", fps }
    var pixels: Int { widthPx * heightPx }
}

public enum VideoFormatChooser {
    /// What the spec asked for (stored as `requested` in every video record).
    public static let requested = VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30)
    static let fps30Tolerance = 0.5

    static func is30(_ o: VideoFormatOption) -> Bool { abs(o.fps - 30) <= fps30Tolerance }

    public static func choose(_ options: [VideoFormatOption], recommended4K: VideoFormatOption?) -> VideoFormatOption? {
        if let r = recommended4K, is30(r), r.widthPx >= 3840 { return r }
        func larger(_ a: VideoFormatOption, _ b: VideoFormatOption) -> Bool {
            if a.pixels != b.pixels { return a.pixels < b.pixels }
            if a.widthPx != b.widthPx { return a.widthPx < b.widthPx }
            return a.fps < b.fps
        }
        if let best = options.filter(is30).max(by: larger) { return best }
        return options.max(by: larger)
    }

    /// 16 Mbit/s up to 1920 x 1440, 40 Mbit/s above (initial picks).
    public static func bitrateBps(for o: VideoFormatOption) -> Int {
        o.pixels <= 1920 * 1440 ? 16_000_000 : 40_000_000
    }

    /// "1920 x 1440, 30 fps". Says "4K" only when the format is at least 3840 wide.
    public static func describe(_ o: VideoFormatOption) -> String {
        let fps = o.fps.rounded() == o.fps ? String(Int(o.fps)) : String(format: "%.1f", o.fps)
        let base = "\(o.widthPx) x \(o.heightPx), \(fps) fps"
        return o.widthPx >= 3840 ? "\(base) (4K)" : base
    }
}
