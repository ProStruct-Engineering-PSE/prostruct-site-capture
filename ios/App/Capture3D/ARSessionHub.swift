#if os(iOS)
import Capture3D
import CaptureModels
import Foundation
import SwiftUI
import UIKit
#if canImport(ARKit)
import ARKit
import RealityKit
#endif

// V-B1 (Agent B): one AR session for the whole app. NEEDS DEVICE TEST: session start/stop, world map save and load,
// relocalisation, the mesh overlay, poses for photos and notes. Only compiled on the macOS CI runner.
//
// The hub owns the single ARSession used by mesh scans and video (it is the session of one RealityKit ARView that the
// capture screens show), so no second camera session ever fights ARKit (docs/V2_ARCHITECTURE.md §6.3). Photos and voice
// notes ask it for the camera pose and the frame ID (SF-n). RoomPlan still runs its own session inside RoomCaptureView;
// `ActiveScan` (PhotoCaptureView.swift) registers it here so the hub knows a room scan is running.
//
// The mesh and video screens: `begin(.mesh, initialWorldMap:)` → open a frame (`ScanFrames.open`) and set
// `currentFrameID` → capture → `await saveWorldMap(frameID:)` (every session, tied or not) → `end()`.

enum ARUse { case roomPlan, mesh, video }

@MainActor
final class ARSessionHub: ObservableObject {
    static let shared = ARSessionHub()

    /// What the session is being used for now (nil = no session running).
    @Published private(set) var use: ARUse?
    /// The scan frame the running session's positions are in, once a capture has opened one.
    @Published var currentFrameID: String?
    /// True while a video records: photos are refused then ("Stop recording to take a photo").
    @Published var isRecordingVideo = false
    /// The open visit's folder (`<Visits>/<id>/`), for world maps. Set by the capture screens before `begin`.
    var visitFolder: URL?

    /// A mesh or video session is running (photos and notes get `scan_pose` from it).
    var isRunning: Bool { use == .mesh || use == .video }

    #if canImport(ARKit)
    /// The one AR view. Created on first use and kept, so its session is the app's single ARSession.
    private(set) lazy var arView: ARView = {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        return view
    }()

    /// The session the mesh and video captures run in.
    var session: ARSession { arView.session }

    /// RoomPlan's own session while a room scan runs (registered by `ActiveScan`).
    private(set) weak var roomPlanSession: ARSession?

    /// The configuration last run, so a capture can continue after an interruption without resetting the frame.
    private(set) var lastConfiguration: ARConfiguration?

    /// Start (or restart) the session for one use. `initialWorldMap` = a saved map to relocalise against; `videoFormat`
    /// = the camera format chosen for video (ignored for a mesh scan).
    @discardableResult
    func begin(_ use: ARUse, initialWorldMap: ARWorldMap?,
               videoFormat: ARConfiguration.VideoFormat? = nil) -> ARSession {
        currentFrameID = nil
        isRecordingVideo = false
        switch use {
        case .roomPlan:
            // RoomPlan runs its own session (RoomCaptureView); nothing to start here.
            self.use = .roomPlan
            return roomPlanSession ?? session
        case .mesh:
            let config = MeshScanAdapter.configuration(initialWorldMap: initialWorldMap)
            arView.debugOptions.insert(.showSceneUnderstanding)
            run(config, reset: true)
        case .video:
            // Scene reconstruction off during video: one heavy job at a time (heat), §6.1.
            let config = ARWorldTrackingConfiguration()
            if let videoFormat { config.videoFormat = videoFormat }
            config.initialWorldMap = initialWorldMap
            arView.debugOptions.remove(.showSceneUnderstanding)
            run(config, reset: true)
        }
        self.use = use
        return session
    }

    /// Run the last configuration again without resetting tracking (after an interruption or the app coming back),
    /// so the session keeps its frame when ARKit can relocalise.
    func resume() {
        guard isRunning, let config = lastConfiguration else { return }
        session.run(config, options: [])
    }

    private func run(_ config: ARConfiguration, reset: Bool) {
        lastConfiguration = config
        session.run(config, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
    }

    /// Stop the session. Call `saveWorldMap(frameID:)` first: the map can only be read while the session runs.
    func end() {
        if isRunning { session.pause() }
        session.delegate = nil
        use = nil
        currentFrameID = nil
        isRecordingVideo = false
        lastConfiguration = nil
    }

    /// RoomPlan's session (from `ActiveScan`): nil when the room scan ends.
    func registerRoomPlan(_ session: ARSession?) {
        roomPlanSession = session
        if session != nil {
            if !isRunning { use = .roomPlan }
        } else if use == .roomPlan {
            use = nil
        }
    }

    /// The camera pose now, in the running capture's frame. Nil when no mesh/video session runs, no frame is open yet,
    /// or tracking is not available.
    func currentPose() -> ScanPose? {
        guard isRunning, let camera = session.currentFrame?.camera else { return nil }
        return pose(of: camera)
    }

    func pose(of camera: ARCamera) -> ScanPose? {
        guard isRunning, let frameID = currentFrameID else { return nil }
        if case .notAvailable = camera.trackingState { return nil }
        let m = camera.transform.columnMajor
        guard m.count == 16, m.allSatisfy(\.isFinite) else { return nil }
        return ScanPose(frameID: frameID, transformM: m)
    }

    // MARK: world maps (local only, never uploaded)

    private func worldMapURL(_ frameID: String) -> URL? {
        visitFolder.map { V2Paths.worldMaps($0).appendingPathComponent("\(frameID).arworldmap") }
    }

    /// Save ARKit's world map for this frame (at the end of every session, tied or not), so a later session can
    /// relocalise into the same frame. A failure only means no relocalisation later; it is not an error for the visit.
    func saveWorldMap(frameID: String) async {
        guard isRunning, let url = worldMapURL(frameID) else { return }
        let session = self.session
        let map: ARWorldMap? = await withCheckedContinuation { cont in
            session.getCurrentWorldMap { map, _ in cont.resume(returning: map) }
        }
        guard let map,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) else { return }
        V2Paths.ensure(url.deletingLastPathComponent())
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func loadWorldMap(frameID: String) -> ARWorldMap? {
        guard let url = worldMapURL(frameID), let data = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }
    #else
    func currentPose() -> ScanPose? { nil }
    func end() { use = nil; currentFrameID = nil; isRecordingVideo = false }
    #endif
}

#if canImport(ARKit)
/// Shows the hub's AR view. A tap reports the surface point under the finger in the session frame (metres), or nil
/// when nothing was hit; used for reference points (FrameTieSheet).
struct HubARView: UIViewRepresentable {
    let hub: ARSessionHub
    var onTap: ((SIMD3<Float>?) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = hub.arView
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        context.coordinator.recognizer = tap
        context.coordinator.onTap = onTap
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) { context.coordinator.onTap = onTap }

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        if let r = coordinator.recognizer { uiView.removeGestureRecognizer(r) }
    }

    final class Coordinator: NSObject {
        weak var view: ARView?
        var recognizer: UITapGestureRecognizer?
        var onTap: ((SIMD3<Float>?) -> Void)?

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view, let onTap else { return }
            let point = g.location(in: view)
            let hit = view.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first
            onTap(hit.map { SIMD3<Float>($0.worldTransform.columns.3.x, $0.worldTransform.columns.3.y,
                                         $0.worldTransform.columns.3.z) })
        }
    }
}
#endif
#endif
