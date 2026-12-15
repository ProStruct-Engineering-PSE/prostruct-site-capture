import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

final class HashingTests: XCTestCase {
    func sha(_ s: String) -> String { Digest.hex(SHA256Hasher.hash(Data(s.utf8))) }
    func md5(_ s: String) -> String { Digest.hex(MD5Hasher.hash(Data(s.utf8))) }

    func testSHA256StandardVectors() {
        // FIPS 180-2 / NIST examples.
        XCTAssertEqual(sha(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(sha("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(sha("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(sha("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"),
                       "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1")
        XCTAssertEqual(sha("The quick brown fox jumps over the lazy dog"),
                       "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592")
    }

    func testSHA256MillionA() {
        var h = SHA256Hasher()
        let chunk = Data(repeating: UInt8(ascii: "a"), count: 1000)
        for _ in 0..<1000 { h.update(chunk) }
        XCTAssertEqual(Digest.hex(h.finalize()), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func testMD5RFC1321Vectors() {
        XCTAssertEqual(md5(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(md5("a"), "0cc175b9c0f1b6a831c399e269772661")
        XCTAssertEqual(md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(md5("message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
        XCTAssertEqual(md5("abcdefghijklmnopqrstuvwxyz"), "c3fcd3d76192e4007dfb496cca67e13b")
        XCTAssertEqual(md5("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"),
                       "d174ab98d277d9f5a5611c2c9f419d9f")
        XCTAssertEqual(md5(String(repeating: "1234567890", count: 8)), "57edf4a22be3c955ac49da2e2107b67a")
        // Content-MD5 is base64 of the raw digest.
        XCTAssertEqual(Digest.base64(MD5Hasher.hash(Data())), "1B2M2Y8AsgTpgAmY7PhCfg==")
    }

    func testStreamingInOddChunksEqualsOneShot() {
        let data = Data((0..<10_007).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        for size in [1, 3, 63, 64, 65, 127, 1000] {
            var s = SHA256Hasher(), m = MD5Hasher()
            var i = 0
            while i < data.count { let c = data[i..<min(i + size, data.count)]; s.update(Data(c)); m.update(Data(c)); i += size }
            XCTAssertEqual(s.finalize(), SHA256Hasher.hash(data), "chunk \(size)")
            XCTAssertEqual(m.finalize(), MD5Hasher.hash(data), "chunk \(size)")
        }
    }

    func testFileDigestsMatchSampleManifest() throws {
        let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        for e in m.files {
            let d = try FileDigests.of(file: samplePackage.appendingPathComponent(e.path), fileSystem: RealFileSystem())
            XCTAssertEqual(d.sha256, e.sha256, e.path)
            XCTAssertEqual(d.bytes, e.bytes, e.path)
        }
    }

    func testBackoffSequenceAndCap() {
        let b = Backoff()
        XCTAssertEqual(b.delay(attempt: 1, unit: 0.5), 5)
        XCTAssertEqual(b.delay(attempt: 2, unit: 0.5), 15)
        XCTAssertEqual(b.delay(attempt: 3, unit: 0.5), 45)
        XCTAssertEqual(b.delay(attempt: 20, unit: 0.5), 1800)
        XCTAssertEqual(b.delay(attempt: 20, unit: 0.999), 1800, "cap holds after jitter")
        XCTAssertEqual(b.delay(attempt: 1, unit: 0), 4, accuracy: 1e-9)
        XCTAssertEqual(b.delay(attempt: 1, unit: 1), 6, accuracy: 1e-9)
    }
}
