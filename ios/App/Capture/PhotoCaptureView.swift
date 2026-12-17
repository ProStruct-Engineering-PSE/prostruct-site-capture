#if os(iOS)
import ARKit
import AVFoundation
import Capture3D
import CaptureModels
import CoreImage
import CoreLocation
import FloorPlan
import ImageIO
import SwiftUI
import UIKit

// B-06: full-resolution photos with tags. NEEDS DEVICE TEST: camera, resolution (12 MP+ is not promised: we record
// the real width_px/height_px, C-12), pose during a scan, GPS, orientation of saved images.
//
// v2 (Agent B, V-B1): while a mesh scan or video session runs (ARSessionHub), the photo comes from that session with
// `scan_pose` in its frame and `position` in the building (V2Records.position); while a video records, Take photo is
// disabled ("Stop recording to take a photo"). In a visit with scan frames, every other photo gets both fields null
// with the reason (PACKAGE_SCHEMA §7.6). NEEDS DEVICE TEST.
//
// Two paths:
// - During a room scan (an AR session is registered in ActiveScan): ARSession.captureHighResolutionFrame (iOS 16+),
//   with the camera transform as the pose in that scan's frame ("scan:R-n").
// - Otherwise: AVCaptureSession + AVCapturePhotoOutput at the camera's largest photo size; pose null with the reason
//   "Taken outside a room scan (shared scan frame is v2)".
// Every photo: JPEG quality 0.92 saved atomically to photos/IMG_nnn.jpg, then `.addPhoto(PhotoMeta)`.

/// What the photo is of. Agent C passes it in.
public struct PhotoContext: Equatable, Sendable {
    public var roomID: String?
    public var checklistItemIDs: [String]
    public var elementIDs: [String]
    public var wallID: String?
    public init(roomID: String? = nil, checklistItemIDs: [String] = [], elementIDs: [String] = [], wallID: String? = nil) {
        self.roomID = roomID; self.checklistItemIDs = checklistItemIDs; self.elementIDs = elementIDs; self.wallID = wallID
    }
}

/// The AR session of the room scan in progress, if any (set by RoomScanScreen while scanning).
@MainActor
final class ActiveScan {
    static let shared = ActiveScan()
    weak var arSession: ARSession?
    var roomID: String?
    /// v2 (V-03): the RoomPlan session's frame name ("session:<uuid>"), so a voice note during the scan gets its pose
    /// in that session's scan frame (`RoomPlanFrames.pose`).
    var sessionFrame: String?
    /// v2: a thin wrapper around ARSessionHub until RoomScanScreen moves over; the hub is told about RoomPlan's session.
    func set(_ session: ARSession?, roomID: String?, sessionFrame: String? = nil) {
        arSession = session; self.roomID = roomID; self.sessionFrame = session == nil ? nil : sessionFrame
        ARSessionHub.shared.registerRoomPlan(session)
    }

    /// The RoomPlan camera's pose in its session's scan frame right now, or nil (no scan, or the setting off).
    func currentScanPose(draft: VisitDraft) -> ScanPose? {
        guard let session = arSession, let frame = sessionFrame,
              let transform = session.currentFrame?.camera.transform.columnMajor else { return nil }
        return RoomPlanFrames.pose(session: frame, transformM: transform, in: draft)
    }
}

enum PhotoJPEG {
    static let quality: CGFloat = 0.92

    /// Pixel size of encoded JPEG data, as stored (before any EXIF orientation is applied by a viewer).
    static func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (w, h)
    }

    /// ARKit's camera image is in the sensor's landscape orientation; turn it upright for the current screen.
    @MainActor static func uprightOrientation() -> CGImagePropertyOrientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.effectiveGeometry.interfaceOrientation ?? .landscapeRight {
        case .portrait: return .right
        case .portraitUpsideDown: return .left
        case .landscapeLeft: return .down
        default: return .up
        }
    }

    /// A1: brightness of a small grey copy (about 64 px) and the EXIF exposure, for `PhotoCheck`.
    static func stats(_ data: Data) -> (ImageStats, PhotoExif?) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return (ImageStats(luma: []), nil) }
        var exif: PhotoExif?
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let e = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let exposure = (e[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
            let iso = (e[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue
            if exposure != nil || iso != nil { exif = PhotoExif(exposureS: exposure, iso: iso) }
        }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 64]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return (ImageStats(luma: []), exif)
        }
        let w = thumb.width, h = thumb.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return (ImageStats(luma: drawn ? pixels : []), exif)
    }

    static func encode(_ image: CIImage) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CIContext().jpegRepresentation(
            of: image, colorSpace: space,
            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality])
    }
}

/// A1: the photo was not saved: the camera gave no picture, or it is very dark and the engineer hasn't chosen to keep it.
enum PhotoRejected: Error { case blank, dark }

/// Saves a captured JPEG and its tags into the visit. Shared by both photo paths and the scan screen's photo button.
@MainActor
enum PhotoSaver {
    /// Checks the picture first (`PhotoCheck`): a blank one is never saved; a very dark one only with `allowDark`.
    /// v2: `v2` = `scan_pose` + `position` and their null reasons (`ScanFrames.v2Position`), journaled right after the
    /// photo and written into capture_v2.json (D-30: never into the photo's JSON); nil = no v2 entry.
    static func save(jpeg: Data, pose: CameraPose?, poseNullReason: String? = nil, gps: GPSFix?, gpsNullReason: String?,
                     writer: VisitWriter, engineerID: String, context: PhotoContext, allowDark: Bool = false,
                     v2: V2Position? = nil) throws -> PhotoMeta {
        guard let (w, h) = PhotoJPEG.pixelSize(jpeg) else { throw CaptureMeta.Problem.badImageSize }
        let (stats, exif) = PhotoJPEG.stats(jpeg)
        let path = pose == nil ? "camera" : "scan"
        switch PhotoCheck.evaluate(stats, exif: exif) {
        case .blank:
            CaptureEvents.record(.capturePhotoBlankRejected, ["path": path, "screen_captured": "\(ScreenCapture.isCaptured)"])
            throw PhotoRejected.blank
        case .dark where !allowDark:
            CaptureEvents.record(.capturePhotoDarkWarned, ["path": path])
            throw PhotoRejected.dark
        default: break
        }
        let id = CaptureMeta.nextPhotoID(in: writer.draft, fileExists: { FileManager.default.fileExists(atPath: writer.fileURL($0).path) })
        let meta = try CaptureMeta.photo(id: id, takenAt: CaptureClock.now(), takenBy: engineerID, roomID: context.roomID,
                                         checklistItemIDs: context.checklistItemIDs, elementIDs: context.elementIDs,
                                         wallID: context.wallID, gps: gps, gpsNullReason: gpsNullReason, pose: pose,
                                         poseNullReason: poseNullReason, widthPx: w, heightPx: h)
        try writer.saveFile(jpeg, at: PackageFormat.photoImage(id))  // file first (atomic) ...
        try writer.apply(.addPhoto(meta))                           // ... then the change that names it
        if let v2 { try writer.apply(.setV2Position(recordID: id, v2)) }  // ... then its v2 entry
        CaptureEvents.record(.capturePhotoSaved, ["photo_id": id, "width_px": "\(w)", "height_px": "\(h)",
                                                  "in_scan": pose == nil ? "false" : "true",
                                                  "scan_pose": v2?.scanPose == nil ? "false" : "true"])
        return meta
    }

    /// High-resolution frame from the running AR session (room scan). Pose = camera transform in the scan frame.
    static func captureFromAR(_ session: ARSession, roomID: String) async throws -> (Data, CameraPose?) {
        let orientation = PhotoJPEG.uprightOrientation()
        let frame: ARFrame = try await withCheckedThrowingContinuation { cont in
            session.captureHighResolutionFrame { frame, error in
                if let frame { cont.resume(returning: frame) } else { cont.resume(throwing: error ?? CaptureFailure.noImage) }
            }
        }
        let image = CIImage(cvPixelBuffer: frame.capturedImage).oriented(orientation)
        guard let data = PhotoJPEG.encode(image) else { throw CaptureFailure.noImage }
        return (data, CaptureMeta.cameraPose(roomID: roomID, transform: frame.camera.transform.columnMajor))
    }
}

enum CaptureFailure: Error { case noImage, notAllowed, noCamera }

/// GPS for photos: started when the camera opens, read at the shutter. Never logged.
@MainActor
final class PhotoLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }
    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }
    func stop() { manager.stopUpdatingLocation() }

    /// The latest fix if it is recent, else nil and why.
    func fix() -> (GPSFix?, String?) {
        switch manager.authorizationStatus {
        case .denied, .restricted: return (nil, "Location permission is off for Site Capture")
        default: break
        }
        guard let loc = manager.location, loc.horizontalAccuracy >= 0, -loc.timestamp.timeIntervalSinceNow < 120 else {
            return (nil, "No GPS fix when the photo was taken (indoors or still searching)")
        }
        return (GPSFix(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                       accuracyM: (loc.horizontalAccuracy * 10).rounded() / 10), nil)
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// Camera for photos outside a room scan: AVCaptureSession at the largest photo size the camera supports.
final class StillCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "capture.still-camera")
    private var pending: CheckedContinuation<Data, Error>?

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CaptureFailure.notAllowed }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do { try self.configure(); self.session.startRunning(); cont.resume() } catch { cont.resume(throwing: error) }
            }
        }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    private func configure() throws {
        guard session.inputs.isEmpty else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CaptureFailure.noCamera
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw CaptureFailure.noCamera }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .quality
        // Largest photo size this camera format supports (iOS 16+).
        if let largest = device.activeFormat.supportedMaxPhotoDimensions
            .max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            output.maxPhotoDimensions = largest
        }
    }

    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                self.pending = cont
                let settings = AVCapturePhotoSettings(format: [
                    AVVideoCodecKey: AVVideoCodecType.jpeg,
                    AVVideoCompressionPropertiesKey: [AVVideoQualityKey: PhotoJPEG.quality],
                ])
                settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                settings.photoQualityPrioritization = .quality
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let cont = pending
        pending = nil
        if let data = photo.fileDataRepresentation(), error == nil {
            cont?.resume(returning: data)
        } else {
            cont?.resume(throwing: error ?? CaptureFailure.noImage)
        }
    }
}

/// Live camera preview for StillCamera.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// A photo taken while this camera screen was open (thumbnail strip).
struct TakenPhoto: Identifiable {
    let id: String
    let thumbnail: UIImage?
    var name: String { CaptureNames.photo(id) }

    /// A small upright copy for the strip (the JPEG's own orientation applied).
    static func thumbnail(_ jpeg: Data) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 200]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// Take one or more photos for the given context. `onSaved` is called after each photo is saved in the visit.
/// UX-C1/C2: the camera stays open for several photos and closes only with Done (`onDone`, or the presenter's dismiss
/// when nil). Each save shows "Saved", the count and a thumbnail. Camera permission off: the reason and Open Settings.
public struct PhotoCaptureView: View {
    private let writer: VisitWriter
    private let engineerID: String
    private let context: PhotoContext
    private let onSaved: (PhotoMeta) -> Void
    private let onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var camera = StillCamera()
    @State private var location = PhotoLocation()
    @State private var busy = false
    @State private var message: String?
    @State private var cameraState: CameraState = .starting
    /// Photos saved while this screen is open, newest last.
    @State private var taken: [TakenPhoto] = []
    /// The "Saved" confirmation over the preview; cleared after a moment.
    @State private var savedBanner: String?
    /// A1: a very dark photo waiting for "Keep" or "Retake".
    @State private var pendingDark: (jpeg: Data, pose: CameraPose?)?
    @ObservedObject private var hub = ARSessionHub.shared

    enum CameraState: Equatable { case starting, ready, notAllowed, unavailable }

    public init(writer: VisitWriter, engineerID: String, context: PhotoContext,
                onSaved: @escaping (PhotoMeta) -> Void, onDone: (() -> Void)? = nil) {
        self.writer = writer; self.engineerID = engineerID; self.context = context; self.onSaved = onSaved
        self.onDone = onDone
    }

    private var inScan: Bool { ActiveScan.shared.arSession != nil || hub.isRunning }
    private var canShoot: Bool {
        !busy && pendingDark == nil && !hub.isRecordingVideo && (inScan || cameraState == .ready)
    }

    /// What the photos are of, in words ("Kitchen"), when the screen that opened the camera named a room.
    private var subject: String? {
        context.roomID.map { CaptureNames.room($0, in: writer.draft, state: PlanSender.state(writer)) }
    }

    private var countText: String {
        switch taken.count {
        case 0: return "No photos taken yet"
        case 1: return "1 photo taken"
        default: return "\(taken.count) photos taken"
        }
    }

    public var body: some View {
        VStack(spacing: 12) {
            topBar
            ZStack(alignment: .top) {
                preview
                if let savedBanner {
                    Label(savedBanner, systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Brand.success, in: Capsule())
                        .padding(.top, 12)
                        .transition(.opacity)
                        .accessibilityIdentifier("photo-saved")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Brand.cornerRadius))
            ScreenCaptureBanner(area: "photo")
            if hub.isRecordingVideo {
                Text(CaptureText.photoBlockedByVideo).font(.callout).foregroundStyle(.secondary)
            }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Brand.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if pendingDark != nil { darkChoice }
            if !taken.isEmpty { strip }
            if inScan || (cameraState != .notAllowed && cameraState != .unavailable) {
                Button { Task { await shoot() } } label: {
                    Label(busy ? "Saving…" : "Take photo", systemImage: "camera.fill").font(.title3.weight(.semibold))
                }
                .buttonStyle(.brandPrimary)
                .disabled(!canShoot)
                .accessibilityIdentifier("take-photo")
            }
        }
        .padding()
        .background(Color.black.ignoresSafeArea())
        // Light text and controls on the black camera background, whatever the app's appearance.
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.success, trigger: taken.count)
        .animation(.easeInOut(duration: 0.2), value: savedBanner)
        .task {
            location.start()
            guard !inScan else { return }
            do {
                try await camera.start()
                cameraState = .ready
            } catch CaptureFailure.notAllowed {
                cameraState = .notAllowed
            } catch {
                cameraState = .unavailable
            }
        }
        .onDisappear { camera.stop(); location.stop() }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(subject.map { "Photos: \($0)" } ?? "Photos").font(.title3.weight(.semibold))
                Text(countText).font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("photo-count")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button(action: close) {
                Text("Done").font(.headline)
                    .padding(.horizontal, 24)
                    .frame(minHeight: Brand.fieldTapHeight)
                    .background(.thinMaterial, in: Capsule())
            }
            .accessibilityLabel(taken.isEmpty ? "Close camera" : "Done, close camera")
            .accessibilityIdentifier("photo-done")
        }
    }

    @ViewBuilder private var preview: some View {
        if hub.isRunning {
            Text("3D scan or video running: the photo is taken from its camera, with its position.")
                .font(.body).foregroundStyle(.white).multilineTextAlignment(.center).padding()
        } else if inScan {
            Text("Room scan running: the photo is taken from the scan camera, with its position.")
                .font(.body).foregroundStyle(.white).multilineTextAlignment(.center).padding()
        } else {
            switch cameraState {
            case .starting:
                ProgressView("Starting camera…").foregroundStyle(.white)
            case .ready:
                CameraPreview(session: camera.session)
                    .accessibilityLabel("Camera view")
            case .notAllowed:
                cameraProblem(title: "Site Capture can't use the camera",
                              detail: "Camera access is turned off. Open Settings, turn on Camera for Site Capture, "
                                + "then come back to the visit.",
                              showSettings: true)
            case .unavailable:
                cameraProblem(title: "The camera isn't available",
                              detail: "Close this screen and try again. If another app is using the camera, close it "
                                + "first. Your visit is saved.",
                              showSettings: false)
            }
        }
    }

    private func cameraProblem(title: String, detail: String, showSettings: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.badge.ellipsis").font(.system(size: 44)).foregroundStyle(Brand.warning)
                .accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(detail).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if showSettings {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: { Label("Open Settings", systemImage: "gear") }
                    .buttonStyle(.brandPrimary)
                    .accessibilityIdentifier("camera-open-settings")
            }
            Button("Close", action: close)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: 480)
    }

    private var darkChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(PhotoCheck.darkMessage, systemImage: "moon.fill").font(.callout).foregroundStyle(Brand.warning)
            HStack(spacing: 12) {
                Button("Retake") { pendingDark = nil; message = nil }
                    .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
                Button("Keep dark photo") { Task { await keepDark() } }
                    .frame(maxWidth: .infinity, minHeight: Brand.fieldTapHeight)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
            }
            .font(.headline)
        }
    }

    /// Thumbnails of the photos taken while this screen is open, newest on the right.
    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(taken) { p in
                        VStack(spacing: 4) {
                            Group {
                                if let img = p.thumbnail {
                                    Image(uiImage: img).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(p.name).font(.footnote).foregroundStyle(.secondary)
                        }
                        .id(p.id)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(p.name), saved")
                    }
                }
            }
            .onChange(of: taken.count) { _, _ in
                if let last = taken.last { withAnimation { proxy.scrollTo(last.id, anchor: .trailing) } }
            }
        }
        .frame(height: 92)
    }

    private func close() {
        if let onDone { onDone() } else { dismiss() }
    }

    @MainActor private func shoot() async {
        guard !hub.isRecordingVideo else { message = CaptureText.photoBlockedByVideo; return }
        busy = true
        defer { busy = false }
        do {
            if hub.isRunning {
                // v2: from the mesh/video session, with scan_pose and position.
                let meta = try await HubPhoto.take(hub: hub, writer: writer, engineerID: engineerID, context: context)
                message = nil
                taken.append(TakenPhoto(id: meta.id, thumbnail: nil))
                showSaved(CaptureNames.photo(meta.id))
                onSaved(meta)
                return
            }
            let (jpeg, pose): (Data, CameraPose?)
            if let ar = ActiveScan.shared.arSession, let room = ActiveScan.shared.roomID {
                (jpeg, pose) = try await PhotoSaver.captureFromAR(ar, roomID: room)
            } else {
                (jpeg, pose) = (try await camera.capture(), nil)
            }
            try saveShot(jpeg: jpeg, pose: pose, allowDark: false)
        } catch PhotoRejected.blank {
            message = PhotoCheck.blankMessage
        } catch PhotoRejected.dark {
            message = nil
        } catch is CaptureMeta.Problem {
            message = "The photo couldn't be read. Try again."
        } catch CaptureFailure.noImage {
            message = "The camera didn't return a photo. Try again."
        } catch {
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "photo"])
            message = ErrorCode.storeWriteFailed.userMessage
        }
    }

    /// Save after the checks. A very dark photo is held in `pendingDark` until the engineer keeps it or retakes.
    @MainActor private func saveShot(jpeg: Data, pose: CameraPose?, allowDark: Bool) throws {
        let (gps, why) = location.fix()
        do {
            // v2: in a visit with scan frames, a photo outside an AR session gets both fields null with the reason.
            let v2 = ScanFrames.v2Position(pose: nil, draft: writer.draft,
                                           reason: pose == nil ? V2Records.noARSessionReason : ScanFrames.roomScanReason)
            let meta = try PhotoSaver.save(jpeg: jpeg, pose: pose, gps: gps, gpsNullReason: why, writer: writer,
                                           engineerID: engineerID, context: context, allowDark: allowDark, v2: v2)
            pendingDark = nil
            message = nil
            taken.append(TakenPhoto(id: meta.id, thumbnail: TakenPhoto.thumbnail(jpeg)))
            showSaved(CaptureNames.photo(meta.id))
            onSaved(meta)
        } catch PhotoRejected.dark {
            pendingDark = (jpeg, pose)
            throw PhotoRejected.dark
        }
    }

    /// "Saved – Photo 4" over the preview for a moment, also read out by VoiceOver.
    @MainActor private func showSaved(_ name: String) {
        let text = "Saved – \(name)"
        savedBanner = text
        AccessibilityNotification.Announcement("\(name) saved").post()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if savedBanner == text { savedBanner = nil }
        }
    }

    @MainActor private func keepDark() async {
        guard let p = pendingDark else { return }
        do { try saveShot(jpeg: p.jpeg, pose: p.pose, allowDark: true) } catch {
            message = ErrorCode.storeWriteFailed.userMessage
        }
    }
}
#endif
