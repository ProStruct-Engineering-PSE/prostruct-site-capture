import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

/// A tiny reader for the binary PLY the writer produces (enough to check every byte means what it should).
struct ParsedPly {
    var header: [String]
    var vertices: [Float]
    var faces: [UInt32]
    var classification: [UInt8]

    init(_ data: Data) throws {
        guard let end = data.range(of: Data("end_header\n".utf8)) else { throw SimulatedCrash() }
        let hdr = String(decoding: data[..<end.lowerBound], as: UTF8.self).split(separator: "\n").map(String.init)
        func count(_ el: String) -> Int {
            hdr.first { $0.hasPrefix("element \(el) ") }.flatMap { Int($0.split(separator: " ")[2]) } ?? 0
        }
        let withClass = hdr.contains("property uchar classification")
        var pos = end.upperBound
        func u32() -> UInt32 {
            let v = data[pos..<pos + 4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
            pos += 4
            return v
        }
        var v: [Float] = [], f: [UInt32] = [], cls: [UInt8] = []
        for _ in 0..<(count("vertex") * 3) { v.append(Float(bitPattern: u32())) }
        for _ in 0..<count("face") {
            let n = data[pos]; pos += 1
            for _ in 0..<n { f.append(u32()) }
            if withClass { cls.append(data[pos]); pos += 1 }
        }
        header = hdr; vertices = v; faces = f; classification = cls
        guard pos == data.endIndex else { throw SimulatedCrash() }
    }
}

final class PlyWriterTests: XCTestCase {
    let tetra = MeshBuffers(vertices: [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1], faces: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3],
                            classification: [1, 2, 3, 4])
    let square = MeshBuffers(vertices: [5, -1, 5, 6, -1, 5, 6, 2, 5, 5, 2, 5], faces: [0, 1, 2, 0, 2, 3], classification: nil)

    func testHeader() {
        let h = PlyWriter.header(vertexCount: 8, faceCount: 6, withClassification: true, frameID: "SF-3")
        XCTAssertTrue(h.hasPrefix("ply\nformat binary_little_endian 1.0\n"))
        XCTAssertTrue(h.contains("comment units m\n"))
        XCTAssertTrue(h.contains("comment frame SF-3\n"))
        XCTAssertTrue(h.contains("element vertex 8\nproperty float x\nproperty float y\nproperty float z\n"))
        XCTAssertTrue(h.contains("element face 6\nproperty list uchar uint vertex_indices\nproperty uchar classification\n"))
        XCTAssertTrue(h.hasSuffix("end_header\n"))
        let plain = PlyWriter.header(vertexCount: 0, faceCount: 0, withClassification: false, frameID: nil)
        XCTAssertFalse(plain.contains("classification"))
        XCTAssertFalse(plain.contains("comment frame"))
    }

    func testWritesChunksWithOffsetIndicesAndReadsBack() throws {
        let dir = tempDir()
        let url = dir.appendingPathComponent("files/meshes/MESH-1.ply")
        let result = try PlyWriter.write([tetra, square], frameID: "SF-3", to: url, fileSystem: RealFileSystem())
        XCTAssertEqual(result.vertexCount, 8)
        XCTAssertEqual(result.faceCount, 6)
        XCTAssertEqual(result.bounds, MeshBounds(min: [0, -1, 0], max: [6, 2, 5]))
        let ply = try ParsedPly(Data(contentsOf: url))
        XCTAssertEqual(ply.vertices, tetra.vertices + square.vertices)
        // The square's indices are offset by the tetrahedron's 4 vertices.
        XCTAssertEqual(ply.faces, tetra.faces + square.faces.map { $0 + 4 })
        // Classification: the chunk without it gets 0 (ARMeshClassification.none).
        XCTAssertEqual(ply.classification, [1, 2, 3, 4, 0, 0])
        // The temp file is gone (renamed into place) and the .tmp folder is next to meshes/.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("files/.tmp").path), [])
    }

    /// The Python validator's own header reader accepts the file and finds the counts and `units m`.
    func testValidatorReadsTheHeader() throws {
        let url = tempDir().appendingPathComponent("meshes/MESH-2.ply")
        _ = try PlyWriter.write([square], frameID: "SF-4", to: url, fileSystem: RealFileSystem())
        let out = try python("""
        import pathlib
        from validate_package import ply_header
        fmt, el, comments = ply_header(pathlib.Path('\(url.path)'))
        print(fmt, el.get('vertex'), el.get('face'), 'units m' in comments, 'frame SF-4' in comments)
        """)
        XCTAssertEqual(out, "binary_little_endian 1.0 4 2 True True")
    }

    /// Review C: the validator also reads the binary body (byte length, face indices, classification property); the
    /// writer's files pass, with and without classification, and a truncated file fails.
    func testValidatorReadsTheBody() throws {
        let dir = tempDir()
        let plain = dir.appendingPathComponent("meshes/MESH-4.ply")
        let classified = dir.appendingPathComponent("meshes/MESH-5.ply")
        _ = try PlyWriter.write([square], frameID: nil, to: plain, fileSystem: RealFileSystem())
        var c = square
        c.classification = Array(repeating: 1, count: square.faces.count / 3)
        _ = try PlyWriter.write([c], frameID: nil, to: classified, fileSystem: RealFileSystem())
        let cut = dir.appendingPathComponent("cut.ply")
        let bytes = try Data(contentsOf: plain)
        try bytes.dropLast(3).write(to: cut)
        let out = try python("""
        import pathlib
        from validate_package import ply_structure, ply_body_problem
        for name in ['\(plain.path)', '\(classified.path)', '\(cut.path)']:
            s = ply_structure(pathlib.Path(name))
            face = [props for n, _, props in s[1] if n == 'face'][0]
            print(ply_body_problem(pathlib.Path(name), s) is None, any(p == 'classification' for p, _, _ in face))
        """)
        XCTAssertEqual(out, "True False\nTrue True\nFalse False")
    }

    func testEmptyMeshAndBadChunks() throws {
        let url = tempDir().appendingPathComponent("meshes/MESH-3.ply")
        let r = try PlyWriter.write([], frameID: nil, to: url, fileSystem: RealFileSystem())
        XCTAssertEqual(r.vertexCount, 0)
        XCTAssertEqual(r.bounds, MeshBounds(min: [0, 0, 0], max: [0, 0, 0]))
        let bad = [MeshBuffers(vertices: [0, 0, 0], faces: [0, 1, 2]),
                   MeshBuffers(vertices: [0, 0], faces: []),
                   MeshBuffers(vertices: [0, 0, 0, 1, 1, 1, 2, 2, 2], faces: [0, 1, 2], classification: [1, 2])]
        for (k, chunk) in bad.enumerated() {
            XCTAssertThrowsError(try PlyWriter.write([square, chunk], frameID: nil, to: url, fileSystem: RealFileSystem())) {
                XCTAssertEqual($0 as? PlyError, .badChunk(1), "case \(k)")
            }
        }
    }

    /// Killed just before the rename: no file at the destination (the half-done file stays in .tmp, which crash
    /// recovery clears).
    func testCrashBeforeRename() throws {
        let dir = tempDir()
        let url = dir.appendingPathComponent("files/meshes/MESH-1.ply")
        let fs = CrashBeforeRenameFileSystem()
        XCTAssertThrowsError(try PlyWriter.write([tetra], frameID: "SF-1", to: url, fileSystem: fs))
        XCTAssertTrue(fs.crashed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let tmp = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("files/.tmp").path)
        XCTAssertEqual(tmp.count, 1)
        XCTAssertTrue(tmp[0].hasPrefix("MESH-1.ply."))
    }
}
