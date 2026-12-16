#if os(iOS) && canImport(ARKit)
import ARKit
import AVFoundation
import Capture3D
import CaptureModels
import CoreMedia
import Foundation

// V-B4 (Agent B): video written from ARKit's own camera frames (`ARFrame.capturedImage`), so no second camera session
// fights ARKit (docs/V2_ARCHITECTURE.md §6.1). NEEDS DEVICE TEST: encoder settings, frame drops, movie fragments
// (a killed recording must stay playable), real resolution and frame rate. Only compiled on the macOS CI runner.
//
// - AVAssetWriter, QuickTime (.mov), one HEVC video input, `expectsMediaDataInRealTime`, no audio (D-26).
// - `movieFragmentInterval` 2 s: the file is readable up to the last fragment if the app is killed (D-28).
// - Timestamps: ARFrame.timestamp minus the first WRITTEN frame's, timescale 600, so pose row 0 (t_s 0) is the first
//   frame in the file even when the very first frame offered was dropped (review C).
// - `append` says `.dropped` when the frame was not written (writer not ready, or a time that does not rise): the
//   caller then writes no pose row, so pose rows = frames. `.failed` = AVAssetWriter itself failed (status .failed):
//   the caller stops recording and tells the engineer (review C).
// - Width and height reported by `finish()` are read back from the finished file, never assumed (never claim 4K); if
//   they can't be read, `finish()` throws and the file is left for VideoRecovery (never the requested size).
// - `finish()` also reports the measured frame rate (frames written / duration) next to the nominal one.
//
// Not thread-safe: call `append` and `finish` from one serial queue (the video session's delegate queue).

final class ARVideoWriter {
    static let timescale: CMTimeScale = 600
    static let codec = ARVideoCodec.name

    let url: URL
    let format: VideoFormatOption
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var firstTimestamp: TimeInterval?
    private var lastTime: CMTime = .negativeInfinity
    private(set) var frameCount = 0
    /// Seconds since the first appended frame, of the last appended frame.
    private(set) var lastFrameS: Double = 0

    struct WriterFailed: Error {}
    /// The finished file's video size could not be read: never replaced by the requested size.
    struct TrackSizeUnreadable: Error {}

    enum AppendResult { case appended, dropped, failed }
    private var sessionStarted = false

    init(url: URL, format: VideoFormatOption, bitrateBps: Int) throws {
        self.url = url
        self.format = format
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: Self.timescale)
        let fps = max(1, Int(format.fps.rounded()))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: format.widthPx,
            AVVideoHeightKey: format.heightPx,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrateBps,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ] as [String: Any],
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw WriterFailed() }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? WriterFailed() }
    }

    /// Append one camera frame. `.dropped` = not written (no pose row for it); `.failed` = the writer failed.
    func append(_ frame: ARFrame) -> AppendResult {
        guard writer.status == .writing else { return writer.status == .failed ? .failed : .dropped }
        if !sessionStarted {
            writer.startSession(atSourceTime: .zero)
            sessionStarted = true
        }
        // Until a frame is really written, the candidate first frame is this one (time 0).
        let first = firstTimestamp ?? frame.timestamp
        let seconds = frame.timestamp - first
        let time = CMTime(seconds: seconds, preferredTimescale: Self.timescale)
        guard time > lastTime, input.isReadyForMoreMediaData else { return .dropped }
        guard adaptor.append(frame.capturedImage, withPresentationTime: time) else {
            return writer.status == .failed ? .failed : .dropped
        }
        firstTimestamp = first
        lastTime = time
        lastFrameS = seconds
        frameCount += 1
        return .appended
    }

    /// AVAssetWriter has failed (disk full, encoder error): nothing more can be written to this file.
    var hasFailed: Bool { writer.status == .failed }

    /// Bytes on disk so far (for the segment limit).
    var bytesOnDisk: Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// Close the file. Returns what was really written; width and height read back from the file; measured fps =
    /// frames written / duration (nil for a single frame).
    func finish() async throws -> (frameCount: Int, durationS: Double, width: Int, height: Int, measuredFps: Double?) {
        guard writer.status == .writing else { throw writer.error ?? WriterFailed() }
        if frameCount == 0 {
            writer.cancelWriting()
            throw WriterFailed()
        }
        input.markAsFinished()
        let w = writer
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            w.finishWriting { cont.resume() }
        }
        guard w.status == .completed else { throw w.error ?? WriterFailed() }
        guard let size = try await Self.trackSize(url), size.width > 0, size.height > 0 else { throw TrackSizeUnreadable() }
        let fps = format.fps > 0 ? format.fps : 30
        let duration = lastFrameS + 1 / fps
        let measured = frameCount > 1 && lastFrameS > 0 ? Double(frameCount - 1) / lastFrameS : nil
        return (frameCount, (duration * 1000).rounded() / 1000, size.width, size.height, measured)
    }

    /// The video track's pixel size as stored in the file.
    static func trackSize(_ url: URL) async throws -> (width: Int, height: Int)? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let size = try await track.load(.naturalSize)
        return (Int(abs(size.width).rounded()), Int(abs(size.height).rounded()))
    }

    /// Camera focal length and centre in pixels, scaled from ARKit's camera image to the recorded size.
    static func intrinsics(_ camera: ARCamera, recordedWidth: Int, recordedHeight: Int) -> CameraIntrinsics? {
        let res = camera.imageResolution
        guard res.width > 0, res.height > 0 else { return nil }
        let sx = Double(recordedWidth) / Double(res.width)
        let sy = Double(recordedHeight) / Double(res.height)
        let k = camera.intrinsics   // column-major 3x3: fx = [0][0], fy = [1][1], cx = [2][0], cy = [2][1]
        let values = [Double(k.columns.0.x) * sx, Double(k.columns.1.y) * sy,
                      Double(k.columns.2.x) * sx, Double(k.columns.2.y) * sy]
        guard values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        return CameraIntrinsics(fxPx: values[0], fyPx: values[1], cxPx: values[2], cyPx: values[3])
    }

    /// One pose row for an appended frame: the camera transform, or null with a reason when tracking is not available.
    static func poseRow(index: Int, timeS: Double, camera: ARCamera) -> PoseRow {
        let (tracking, reason) = ARTracking.state(camera.trackingState)
        let t = (timeS * 10_000).rounded() / 10_000
        if tracking == .notAvailable {
            return PoseRow(i: index, tS: t, tracking: tracking, trackingReason: reason, transformM: nil,
                           nullReason: "Tracking not available for this frame")
        }
        return PoseRow(i: index, tS: t, tracking: tracking, trackingReason: reason,
                       transformM: camera.transform.columnMajor, nullReason: nil)
    }
}

extension ARConfiguration.VideoFormat {
    /// As CaptureKit's plain format option (`VideoFormatChooser`).
    var option: VideoFormatOption {
        VideoFormatOption(widthPx: Int(imageResolution.width), heightPx: Int(imageResolution.height),
                          fps: Double(framesPerSecond))
    }
}
#endif
