import CaptureCore
import CaptureModels
import Foundation

// V-01: the mesh as PLY (docs/PACKAGE_SCHEMA.md §7.4): binary little-endian, float x y z per vertex (metres, scan
// frame), triangles as `list uchar uint vertex_indices`, optional `uchar classification` per face (ARKit's
// ARMeshClassification raw value). Header comments `units m` (required by the validator) and `frame SF-n`.

/// One piece of a mesh as plain numbers (the iOS adapter copies one ARMeshAnchor into one of these).
public struct MeshBuffers: Equatable, Sendable {
    /// x, y, z triples, metres, already moved into the session frame with the anchor's transform.
    public var vertices: [Float]
    /// Triangle vertex indices into THIS chunk's vertices (0-based); the writer offsets them per chunk.
    public var faces: [UInt32]
    /// One per face (ARMeshClassification raw value), or nil.
    public var classification: [UInt8]?
    public init(vertices: [Float], faces: [UInt32], classification: [UInt8]? = nil) {
        self.vertices = vertices; self.faces = faces; self.classification = classification
    }
    public var vertexCount: Int { vertices.count / 3 }
    public var faceCount: Int { faces.count / 3 }
}

public enum PlyError: Error, Equatable, Sendable {
    /// Chunk `n`: vertices not in triples, faces not in triples, an index past its vertices, or a classification
    /// count that differs from the face count.
    case badChunk(Int)
}

public enum PlyWriter {
    /// Bytes written per append (each append is fsynced).
    static let flushBytes = 4 << 20

    public static func header(vertexCount: Int, faceCount: Int, withClassification: Bool, frameID: String?) -> String {
        var lines = ["ply", "format binary_little_endian 1.0", "comment ProStruct Site Capture mesh scan",
                     "comment units m"]
        if let f = frameID { lines.append("comment frame \(f)") }
        lines += ["element vertex \(vertexCount)", "property float x", "property float y", "property float z",
                  "element face \(faceCount)", "property list uchar uint vertex_indices"]
        if withClassification { lines.append("property uchar classification") }
        lines.append("end_header")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Streams all chunks into one binary little-endian PLY (indices offset per chunk). Atomic: written to a temp file
    /// in the `.tmp` folder next to the target's folder (for `files/meshes/MESH-1.ply` that is `files/.tmp/`, which
    /// crash recovery clears), fsynced, then renamed into place. Returns the counts and the bounds (metres).
    public static func write(_ chunks: [MeshBuffers], frameID: String?, to url: URL, fileSystem: FileSystem)
        throws -> (vertexCount: Int, faceCount: Int, bounds: MeshBounds) {
        var vertexCount = 0, faceCount = 0
        var withClassification = false
        var lo: [Float] = [.infinity, .infinity, .infinity], hi: [Float] = [-.infinity, -.infinity, -.infinity]
        for (n, c) in chunks.enumerated() {
            guard c.vertices.count % 3 == 0, c.faces.count % 3 == 0,
                  c.faces.allSatisfy({ Int($0) < c.vertexCount }), c.vertices.allSatisfy(\.isFinite) else {
                throw PlyError.badChunk(n)
            }
            if let cls = c.classification {
                guard cls.count == c.faceCount else { throw PlyError.badChunk(n) }
                withClassification = true
            }
            vertexCount += c.vertexCount
            faceCount += c.faceCount
            var k = 0
            while k < c.vertices.count {
                for a in 0..<3 {
                    lo[a] = Swift.min(lo[a], c.vertices[k + a]); hi[a] = Swift.max(hi[a], c.vertices[k + a])
                }
                k += 3
            }
        }
        let bounds = vertexCount == 0
            ? MeshBounds(min: [0, 0, 0], max: [0, 0, 0])
            : MeshBounds(min: lo.map { round4(Double($0)) }, max: hi.map { round4(Double($0)) })

        let tmpDir = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".tmp")
        try fileSystem.createDirectory(tmpDir)
        try fileSystem.createDirectory(url.deletingLastPathComponent())
        let tmp = tmpDir.appendingPathComponent("\(url.lastPathComponent).\(UUID().uuidString).part")
        do {
            try fileSystem.writeAndSync(Data(header(vertexCount: vertexCount, faceCount: faceCount,
                                                    withClassification: withClassification, frameID: frameID).utf8),
                                        to: tmp)
            var buf: [UInt8] = []
            buf.reserveCapacity(flushBytes + 64)
            func flushIfFull(_ force: Bool = false) throws {
                if buf.count >= flushBytes || (force && !buf.isEmpty) {
                    try fileSystem.appendAndSync(Data(buf), to: tmp)
                    buf.removeAll(keepingCapacity: true)
                }
            }
            for c in chunks {
                for v in c.vertices { appendLE(v.bitPattern, &buf) }
                try flushIfFull()
            }
            var offset: UInt32 = 0
            for c in chunks {
                var f = 0
                while f < c.faces.count {
                    buf.append(3)
                    appendLE(c.faces[f] + offset, &buf)
                    appendLE(c.faces[f + 1] + offset, &buf)
                    appendLE(c.faces[f + 2] + offset, &buf)
                    if withClassification { buf.append(c.classification?[f / 3] ?? 0) }
                    f += 3
                }
                offset += UInt32(c.vertexCount)
                try flushIfFull()
            }
            try flushIfFull(true)
            try fileSystem.rename(tmp, to: url)
        } catch {
            try? fileSystem.remove(tmp)
            throw error
        }
        return (vertexCount, faceCount, bounds)
    }

    static func appendLE(_ v: UInt32, _ buf: inout [UInt8]) {
        let le = v.littleEndian
        buf.append(UInt8(truncatingIfNeeded: le)); buf.append(UInt8(truncatingIfNeeded: le >> 8))
        buf.append(UInt8(truncatingIfNeeded: le >> 16)); buf.append(UInt8(truncatingIfNeeded: le >> 24))
    }

    static func round4(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
}
