#if os(iOS) && canImport(ARKit)
import ARKit
import Capture3D
import CaptureModels
import Foundation
import Metal
import ModelIO
import SceneKit
import SceneKit.ModelIO

// V-B2 (Agent B): ARKit scene reconstruction → plain `MeshBuffers` (CaptureKit) → PLY (CaptureKit `PlyWriter`) and USDZ
// (ModelIO, SceneKit as a fallback). NEEDS DEVICE TEST: mesh anchors, classification, raycast distance, USDZ export,
// memory and heat on a long exterior scan. Only compiled on the macOS CI runner.
//
// This file deliberately does not import RealityKit: RealityKit has its own `MeshBuffers` type.
//
// Threading: the session delegate runs on `queue` (a serial background queue), so copying mesh geometry never blocks
// the screen. ARFrames are never kept (ARKit stalls when frames are retained): each callback reads the numbers it
// needs and lets the frame go. Status goes to the screen on the main queue.

/// What the scan screen shows, refreshed about every 0.5 s.
struct MeshLiveStatus: Equatable {
    var vertexCount = 0
    var faceCount = 0
    var coverage = CoverageGrid()
    /// Distance from the iPad to the surface at the screen centre (metres), nil = nothing hit.
    var distanceM: Double?
    var tracking: TrackingState = .notAvailable
    var trackingReason: TrackingReason?
}

final class MeshScanAdapter: NSObject, ARSessionDelegate, @unchecked Sendable {
    /// Geometry copy interval (initial pick, NEEDS DEVICE TEST).
    static let copyIntervalS: TimeInterval = 0.5
    /// Coverage grid rebuild interval.
    static let coverageIntervalS: TimeInterval = 1.0
    /// Range raycast interval.
    static let rangeIntervalS: TimeInterval = 0.25

    /// LiDAR scene reconstruction is available (iPad Pro / iPhone Pro). Without it: CAPTURE_NOT_SUPPORTED.
    static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    }

    static func configuration(initialWorldMap: ARWorldMap?) -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        config.initialWorldMap = initialWorldMap
        return config
    }

    let queue = DispatchQueue(label: "com.prostructengineering.sitecapture.mesh")

    // Only touched on `queue`.
    private var chunks: [UUID: Capture3D.MeshBuffers] = [:]
    private var pending: [UUID: ARMeshAnchor] = [:]
    private var lastCopy: TimeInterval = 0
    private var lastCoverage: TimeInterval = 0
    private var lastRange: TimeInterval = 0
    private var status = MeshLiveStatus()
    private let relocalise = RelocaliseWatcher()
    private var watchingRelocalisation = false

    /// Called on the main queue.
    var onStatus: ((MeshLiveStatus) -> Void)?
    /// The session was interrupted (call, camera taken by another app, Split View).
    var onInterrupted: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?
    /// Relocalised against the initial world map (seconds it took).
    var onRelocalised: ((Int) -> Void)?
    var onFailed: (() -> Void)?

    func attach(to session: ARSession, watchRelocalisation: Bool) {
        queue.sync {
            chunks = [:]; pending = [:]; status = MeshLiveStatus()
            watchingRelocalisation = watchRelocalisation
            if watchRelocalisation { relocalise.start() } else { relocalise.stop() }
        }
        session.delegateQueue = queue
        session.delegate = self
    }

    /// Relocalisation is still being waited for and its time is up.
    var relocalisationTimedOut: Bool { queue.sync { watchingRelocalisation && relocalise.timedOut } }

    func stopWatchingRelocalisation() { queue.async { self.watchingRelocalisation = false; self.relocalise.stop() } }

    /// Every mesh anchor of the session now, with its latest transform (call at "Stop and save"). Classification is
    /// kept only when every chunk has it, so the PLY has one layout.
    func finalChunks(from session: ARSession) -> [Capture3D.MeshBuffers] {
        queue.sync {
            let anchors = session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
            var all = anchors.map(Self.buffers(of:)).filter { !$0.faces.isEmpty }
            if all.isEmpty { all = Array(chunks.values).filter { !$0.faces.isEmpty } }
            return Self.sameLayout(all)
        }
    }

    static func sameLayout(_ chunks: [Capture3D.MeshBuffers]) -> [Capture3D.MeshBuffers] {
        guard chunks.contains(where: { $0.classification == nil }) else { return chunks }
        return chunks.map { var c = $0; c.classification = nil; return c }
    }

    // MARK: ARSessionDelegate (on `queue`)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let now = frame.timestamp
        let (tracking, reason) = ARTracking.state(frame.camera.trackingState)
        status.tracking = tracking
        status.trackingReason = reason
        if watchingRelocalisation, relocalise.update(frame.camera.trackingState) {
            let seconds = relocalise.elapsedS
            watchingRelocalisation = false
            DispatchQueue.main.async { self.onRelocalised?(seconds) }
        }
        guard now - lastRange >= Self.rangeIntervalS else { return }
        lastRange = now
        // Range guidance: raycast from the screen centre (normalised image point 0.5, 0.5).
        let query = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: .estimatedPlane, alignment: .any)
        let camera = frame.camera.transform.columns.3
        if let hit = session.raycast(query).first {
            let p = hit.worldTransform.columns.3
            status.distanceM = Double(simd_distance(SIMD3<Float>(camera.x, camera.y, camera.z), SIMD3<Float>(p.x, p.y, p.z)))
        } else {
            status.distanceM = nil
        }
        publish()
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { collect(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { collect(anchors) }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for a in anchors { chunks[a.identifier] = nil; pending[a.identifier] = nil }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { self.onInterrupted?() }
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        DispatchQueue.main.async { self.onInterruptionEnded?() }
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.onFailed?() }
    }

    private func collect(_ anchors: [ARAnchor]) {
        for case let mesh as ARMeshAnchor in anchors { pending[mesh.identifier] = mesh }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCopy >= Self.copyIntervalS, !pending.isEmpty else { return }
        lastCopy = now
        for (id, anchor) in pending { chunks[id] = Self.buffers(of: anchor) }
        pending = [:]
        status.vertexCount = chunks.values.reduce(0) { $0 + $1.vertices.count / 3 }
        status.faceCount = chunks.values.reduce(0) { $0 + $1.faces.count / 3 }
        if now - lastCoverage >= Self.coverageIntervalS {
            lastCoverage = now
            var grid = CoverageGrid()
            for c in chunks.values { grid.add(vertices: c.vertices) }
            status.coverage = grid
        }
        publish()
    }

    private func publish() {
        let s = status
        DispatchQueue.main.async { self.onStatus?(s) }
    }

    // MARK: copying ARKit geometry into plain values

    /// One anchor's geometry: vertices moved into the session frame with the anchor's transform, triangle indices,
    /// and one classification byte per face when ARKit gives them.
    static func buffers(of anchor: ARMeshAnchor) -> Capture3D.MeshBuffers {
        let g = anchor.geometry
        let t = anchor.transform

        let vs = g.vertices
        var vertices = [Float]()
        vertices.reserveCapacity(vs.count * 3)
        let vBase = vs.buffer.contents()
        for i in 0..<vs.count {
            let p = vBase.advanced(by: vs.offset + vs.stride * i).assumingMemoryBound(to: Float.self)
            let w = t * SIMD4<Float>(p[0], p[1], p[2], 1)
            vertices.append(w.x); vertices.append(w.y); vertices.append(w.z)
        }

        let fs = g.faces
        var faces = [UInt32]()
        if fs.indexCountPerPrimitive == 3 {
            let n = fs.count * 3
            faces.reserveCapacity(n)
            let fBase = fs.buffer.contents()
            if fs.bytesPerIndex == 4 {
                let p = fBase.assumingMemoryBound(to: UInt32.self)
                for i in 0..<n { faces.append(p[i]) }
            } else if fs.bytesPerIndex == 2 {
                let p = fBase.assumingMemoryBound(to: UInt16.self)
                for i in 0..<n { faces.append(UInt32(p[i])) }
            }
        }

        var classes: [UInt8]?
        if let c = g.classification, c.count == fs.count, !faces.isEmpty {
            let cBase = c.buffer.contents()
            classes = (0..<c.count).map { cBase.advanced(by: c.offset + c.stride * $0).assumingMemoryBound(to: UInt8.self).pointee }
        }
        return Capture3D.MeshBuffers(vertices: vertices, faces: faces, classification: classes)
    }

    // MARK: USDZ

    struct ExportFailed: Error {}

    /// The mesh as a USDZ file (one ModelIO mesh per chunk, positions in metres in the scan frame). ModelIO's own
    /// export first; SceneKit's writer if ModelIO can't write USDZ on this iOS version. NEEDS DEVICE TEST.
    /// Units (review C): the numbers are metres and the up axis is set to y (ARKit). Neither ModelIO's MDLAsset nor
    /// SceneKit's SCNScene has a public setting for USD's `metersPerUnit`, so whether a viewer reads the file as metres
    /// (USD's default without it is centimetres) is NEEDS DEVICE TEST (open MESH-n.usdz in Quick Look on the Mac and
    /// check a known length). The PLY (header `comment units m`) is the file with stated units.
    func exportUSDZ(_ chunks: [Capture3D.MeshBuffers], to url: URL) throws {
        try Self.exportUSDZ(chunks, to: url)
    }

    static func exportUSDZ(_ chunks: [Capture3D.MeshBuffers], to url: URL) throws {
        let allocator = MDLMeshBufferDataAllocator()
        let asset = MDLAsset(bufferAllocator: allocator)
        asset.upAxis = SIMD3<Float>(0, 1, 0)  // ARKit frames are y up
        for c in chunks where !c.faces.isEmpty && !c.vertices.isEmpty {
            let vData = c.vertices.withUnsafeBufferPointer { Data(buffer: $0) }
            let iData = c.faces.withUnsafeBufferPointer { Data(buffer: $0) }
            let vBuf = allocator.newBuffer(with: vData, type: .vertex)
            let iBuf = allocator.newBuffer(with: iData, type: .index)
            let sub = MDLSubmesh(indexBuffer: iBuf, indexCount: c.faces.count, indexType: .uInt32,
                                 geometryType: .triangles, material: nil)
            let desc = MDLVertexDescriptor()
            desc.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0,
                                                    bufferIndex: 0)
            desc.layouts[0] = MDLVertexBufferLayout(stride: MemoryLayout<Float>.size * 3)
            let mesh = MDLMesh(vertexBuffer: vBuf, vertexCount: c.vertices.count / 3, descriptor: desc,
                               submeshes: [sub])
            asset.add(mesh)
        }
        try? FileManager.default.removeItem(at: url)
        if MDLAsset.canExportFileExtension("usdz") {
            do {
                try asset.export(to: url)
                if FileManager.default.fileExists(atPath: url.path) { return }
            } catch {
                // fall through to SceneKit
            }
        }
        let scene = SCNScene(mdlAsset: asset)
        guard scene.write(to: url, options: nil, delegate: nil, progressHandler: nil),
              FileManager.default.fileExists(atPath: url.path) else { throw ExportFailed() }
    }
}
#endif
