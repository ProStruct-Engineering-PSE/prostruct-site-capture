import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Independent review C (v2): failing tests for real problems found by attacking the resumable upload path.

/// Behaves like the app's `BackgroundChunkTransport` (ios/App/Platform/BackgroundChunkTransport.swift:103-115): any
/// status other than 200/201/308/404/410 becomes `uploadNetwork`, so storage's 400 BadDigest at the last chunk reaches
/// the queue as a network error. Storage (like GCS and our local stand-in, server/src/storage/local.ts) forgets the
/// session after a BadDigest.
final class BackgroundLikeTransport: ResumableTransport, @unchecked Sendable {
    let inner: FakeResumableStorage
    init(_ inner: FakeResumableStorage) { self.inner = inner }
    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        try await inner.startResumable(visitID: visitID, file: file)
    }
    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        try await inner.resumableStatus(visitID: visitID, uploadID: uploadID)
    }
    func cancelResumable(visitID: String, uploadID: String) async throws {
        try await inner.cancelResumable(visitID: visitID, uploadID: uploadID)
    }
    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome { try await inner.queryOffset(session) }
    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome {
        do {
            return try await inner.putChunk(fileAt: url, range: range, session: session)
        } catch let e as ServerError where e.code == .uploadChecksumMismatch {
            inner.locked { inner.sessions[session.uploadID]?.gone = true }
            throw ServerError(code: .uploadNetwork)
        }
    }
}

final class ReviewCAttackTests: ResumableTestCase {
    /// With the background chunk transport the app really uses, a local file that changed after sealing is never
    /// detected: every run re-sends the whole (multi-GB) file, storage refuses it at the end, and the queue calls it a
    /// network error and starts over. Expected: PACKAGE_INVALID after the first refusal (as with the foreground
    /// transport, ResumableUploadTests.testLocalFileChangedIsPackageInvalid).
    func testREVIEWC_changedFileWithBackgroundTransportBecomesPackageInvalid() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        let bg = BackgroundLikeTransport(storage)
        func q() -> UploadQueue {
            UploadQueue(visitsRoot: root, transport: server, clock: clock, random: MidRandom(), resumable: bg,
                        network: AlwaysUnmetered())
        }
        try await q().enqueue(pkg)
        let h = try FileHandle(forWritingTo: pkg.fileURL("video/VID-1.mov"))
        try h.seek(toOffset: 39 * UInt64(MiB)); h.write(Data(repeating: 0xEE, count: 100)); try h.close()
        var last: UploadStatus?
        for _ in 0..<3 {
            clock.advance(3600)
            last = await q().run(visitID: visitID, ignoringBackoff: true)
            if last?.phase == .blocked(.packageInvalid) { break }
        }
        XCTAssertEqual(last?.phase, .blocked(.packageInvalid),
                       "starts=\(storage.starts.count) chunks=\(storage.chunkStarts.count) lastError=\(String(describing: last?.lastError))")
    }
}
