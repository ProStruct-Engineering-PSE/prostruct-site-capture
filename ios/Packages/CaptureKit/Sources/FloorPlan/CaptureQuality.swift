import CaptureModels
import Foundation

// A1: checks on a photo or voice note BEFORE it is saved and counted.
//
// First iPhone test: while a Mac app mirrored the phone's screen (UIScreen.isCaptured), iOS handed the app black video
// and silent audio. Photos with every pixel 0 (EXIF exposure 0, ISO 0) and a voice note held ~3 s whose file had
// 0.02 s of audio at -120 dB were saved and marked their checklist items done.
//
// The app decodes a small copy of the photo (about 64 px wide, 8-bit grey) and reads the file's real audio length
// and loudest sample; these pure rules decide. They are plain Swift so they are tested on Linux.

/// Brightness of a small grey copy of the photo (0 = black, 255 = white), one byte per pixel.
public struct ImageStats: Equatable, Sendable {
    public var count: Int
    public var mean: Double
    public var maxLuma: UInt8
    public var minLuma: UInt8
    public init(luma: [UInt8]) {
        count = luma.count
        maxLuma = luma.max() ?? 0
        minLuma = luma.min() ?? 0
        mean = luma.isEmpty ? 0 : Double(luma.reduce(0) { $0 + Int($1) }) / Double(luma.count)
    }
}

/// From the photo's EXIF, when present. Zero exposure time and zero ISO mean the sensor never exposed.
public struct PhotoExif: Equatable, Sendable {
    public var exposureS: Double?
    public var iso: Double?
    public init(exposureS: Double?, iso: Double?) { self.exposureS = exposureS; self.iso = iso }
    var neverExposed: Bool { exposureS == 0 && iso == 0 }
}

public enum PhotoCheck {
    public enum Result: Equatable, Sendable {
        case ok
        /// Real but very dark (attic, crawl space): warn, the engineer may keep it.
        case dark
        /// The camera gave no picture: not saved, the item is not completed.
        case blank
    }

    /// Brightest pixel at or below this (of 255) = no picture. JPEG noise on a black frame stays at 0-3.
    public static let blankMaxLuma: UInt8 = 3
    /// With EXIF exposure 0 and ISO 0, an average at or below this is also no picture.
    public static let blankMeanWhenNotExposed = 10.0
    /// Without EXIF (the AR frame path writes none): a frame this flat (brightest minus darkest) and at or below
    /// `blankMeanWhenNotExposed` on average is no picture either. A real dark room still has some variation.
    public static let blankFlatRange: UInt8 = 2
    /// Average below this (of 255) = very dark: warn.
    public static let darkMean = 30.0

    public static func evaluate(_ s: ImageStats, exif: PhotoExif?) -> Result {
        if s.count == 0 || s.maxLuma <= blankMaxLuma { return .blank }
        if exif?.neverExposed == true && s.mean <= blankMeanWhenNotExposed { return .blank }
        if exif == nil && s.maxLuma - s.minLuma <= blankFlatRange && s.mean <= blankMeanWhenNotExposed { return .blank }
        return s.mean < darkMean ? .dark : .ok
    }

    public static let blankMessage = "The camera gave no picture (the photo is completely black). It was not saved. "
        + "Retake it. If the screen is being mirrored or recorded, stop that first."
    public static let darkMessage = "This photo is very dark. Keep it, or add light and retake."
}

public enum VoiceNoteCheck {
    public enum Reason: Equatable, Sendable {
        /// The audio file is much shorter than the time the button was held (audio was blocked).
        case fileTooShort
        /// The file holds digital silence (the microphone gave nothing).
        case silent
        /// Shorter than the minimum.
        case tooShort
        /// The recorded file could not be read.
        case unreadable

        public var code: String {
            switch self {
            case .fileTooShort: return "file_too_short"
            case .silent: return "silent"
            case .tooShort: return "too_short"
            case .unreadable: return "unreadable"
            }
        }

        public var message: String {
            switch self {
            case .fileTooShort, .silent:
                return "The microphone recorded nothing. The note was not saved. Record it again. If the screen is "
                    + "being mirrored or recorded, stop that first."
            case .tooShort: return "Too short: hold the button while you talk."
            case .unreadable: return "The recording couldn't be read. The note was not saved. Record it again."
            }
        }
    }

    public enum Result: Equatable, Sendable {
        /// Keep it. `durationS` is the file's own length (what goes in the package).
        case ok(durationS: Double)
        case rejected(Reason)
    }

    public static let minimumSeconds = 0.5
    /// A hold of at least 1 s whose file is under this share of it was blocked.
    public static let minimumShareOfHold = 0.6
    /// Loudest sample at or below this (dB full scale) = digital silence. A quiet room is around -60 dB.
    public static let silenceDB: Float = -90

    /// `fileDurationS`: length of the finished file (nil if unreadable). `heldS`: how long the button was held.
    /// `peakDB`: loudest sample in the file, dB full scale (nil if it couldn't be measured).
    public static func evaluate(fileDurationS: Double?, heldS: Double, peakDB: Float?) -> Result {
        guard let d = fileDurationS, d.isFinite, d >= 0 else { return .rejected(.unreadable) }
        if heldS >= 1 && d < heldS * minimumShareOfHold { return .rejected(.fileTooShort) }
        if d < minimumSeconds { return .rejected(.tooShort) }
        // A loudness that couldn't be measured is not taken as sound (the mirroring case gave unreadable silence).
        guard let p = peakDB else { return .rejected(.unreadable) }
        if p <= silenceDB { return .rejected(.silent) }
        return .ok(durationS: (d * 100).rounded() / 100)
    }
}

/// Shown on the photo, voice note and room scan screens while the screen is captured or mirrored.
public enum ScreenCaptureWarning {
    public static let text = "Screen mirroring can block the camera and microphone. Stop it before capturing."
}
