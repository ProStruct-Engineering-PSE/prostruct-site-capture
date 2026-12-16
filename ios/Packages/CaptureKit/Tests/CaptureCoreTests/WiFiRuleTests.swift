import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Network that is unmetered for the first `unmeteredCalls` questions, then metered.
final class DroppingWiFi: NetworkStatusSource, @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    init(unmeteredCalls: Int) { left = unmeteredCalls }
    func current() -> NetworkKind {
        lock.lock(); defer { lock.unlock() }
        if left > 0 { left -= 1; return .unmetered }
        return .metered
    }
}

/// Video uploads only on Wi-Fi (unmetered) unless the engineer allows cellular for the visit; everything else goes on
/// any network (docs/V2_ARCHITECTURE.md §7.4).
final class WiFiRuleTests: ResumableTestCase {
    /// Review C (D-29): with the "3D scans and video" setting off the app uploads exactly like v1: no resumable
    /// session, no Wi-Fi rule, every file by the single signed PUT, even on cellular. Turned on again, the rules apply.
    func testSettingOffUploadsLikeV1() async throws {
        let net = FakeNetwork(.metered)
        let flag = LockedFlag(false)
        func q() -> UploadQueue {
            UploadQueue(visitsRoot: root, transport: server, clock: clock, random: MidRandom(), resumable: storage,
                        network: net, v2Enabled: { flag.value })
        }
        let pkg = try makePackage(bigBytes: 40 * MiB, extra: [("video/VID-2.mov", 3_000, "video/quicktime")])
        try await q().enqueue(pkg)
        let s = await q().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.starts, [], "no resumable session with the setting off")
        XCTAssertEqual(Set(server.putPaths), ["photos/IMG_001.jpg", "video/VID-1.poses.jsonl", "video/VID-1.mov", "video/VID-2.mov"])
        XCTAssertEqual(s?.waitingForWiFiBytes, 0)
        XCTAssertNil(s?.lastError)

        // The same queue with the setting on: the rules come back (gate read on every run).
        flag.value = true
        XCTAssertEqual(V2GatedNetwork(net, v2Enabled: { flag.value }).current(), .metered)
        flag.value = false
        XCTAssertEqual(V2GatedNetwork(net, v2Enabled: { flag.value }).current(), .unmetered)
    }

    func testVideoWaitsOthersGoThenCellularOverride() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let net = FakeNetwork(.metered)
        let pkg = try makePackage(bigBytes: 40 * MiB, extra: [("video/VID-2.mov", 3_000, "video/quicktime")])
        try await queue(log: log, network: net).enqueue(pkg)
        var s = await queue(log: log, network: net).run(visitID: visitID)
        // Photos and the pose log are up and verified; both videos (big resumable and small single-PUT) wait.
        XCTAssertEqual(Set(server.putPaths), ["photos/IMG_001.jpg", "video/VID-1.poses.jsonl"])
        XCTAssertEqual(storage.starts, [])
        XCTAssertEqual(s?.lastError, .uploadWaitingForWifi)
        XCTAssertNil(s?.nextAttemptAt, "not a failure: no backoff; the app runs the queue when the network changes")
        XCTAssertEqual(s?.waitingForWiFiBytes, 40 * MiB + 3_000)
        XCTAssertEqual(s?.filesVerified, 2)
        guard case .uploading? = s?.phase else { return XCTFail("\(String(describing: s?.phase))") }
        XCTAssertFalse(server.finalized)
        XCTAssertEqual(events(log).filter { $0 == .uploadWaitingForWifi }.count, 1, "once per run")
        XCTAssertEqual(try diskQueue().consecutiveFailures, 0)

        // "Upload video on cellular": stored in the queue, logged, and the video goes now.
        try await queue(log: log, network: net).allowCellularVideo(visitID: visitID)
        XCTAssertTrue(try diskQueue().cellularVideoAllowed)
        XCTAssertTrue(events(log).contains(.uploadCellularAllowed))
        let afterAllow = await queue(log: log, network: net).status(visitID: visitID)
        XCTAssertEqual(afterAllow?.waitingForWiFiBytes, 0)
        s = await queue(log: log, network: net).run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertNil(s?.lastError)
        XCTAssertTrue(server.putPaths.contains("video/VID-2.mov"))
    }

    func testVideoGoesWhenWiFiComesBack() async throws {
        let net = FakeNetwork(.none)
        try await queue(network: net).enqueue(try makePackage(bigBytes: 40 * MiB))
        var s = await queue(network: net).run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadWaitingForWifi)
        XCTAssertEqual(s?.waitingForWiFiBytes, 40 * MiB)
        net.set(.unmetered)
        let st = await queue(network: net).status(visitID: visitID)
        XCTAssertEqual(st?.waitingForWiFiBytes, 0)
        s = await queue(network: net).run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertFalse(try diskQueue().cellularVideoAllowed)
    }

    /// Wi-Fi drops in the middle of a large video: it stops after the committed chunk and resumes from there later.
    func testWiFiDropsMidVideo() async throws {
        let net = DroppingWiFi(unmeteredCalls: 2)  // the run's check + the first chunk's check
        try await queue(network: net).enqueue(try makePackage(bigBytes: 40 * MiB))
        let s = await queue(network: net).run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadWaitingForWifi)
        XCTAssertEqual(storage.chunkStarts, [0])
        XCTAssertEqual(try bigFile().resumable?.committedBytes, 16 * MiB)
        let done = await queue(network: AlwaysUnmetered()).run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(done?.phase, .uploaded)
        XCTAssertEqual(storage.chunkStarts, [0, 16 * MiB, 32 * MiB])
    }

    /// Meshes and other large non-video files go over cellular (resumable).
    func testLargeMeshGoesOnCellular() async throws {
        let net = FakeNetwork(.metered)
        try await queue(network: net).enqueue(try makePackage(bigBytes: 40 * MiB, bigPath: "meshes/MESH-1.ply",
                                                              bigType: "application/x-ply"))
        let s = await queue(network: net).run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(s?.waitingForWiFiBytes, 0)
        XCTAssertTrue(ResumablePolicy.isWiFiOnly(contentType: "video/quicktime"))
        XCTAssertTrue(ResumablePolicy.isWiFiOnly(contentType: "Video/MP4"))
        XCTAssertFalse(ResumablePolicy.isWiFiOnly(contentType: "application/x-ndjson"))
        XCTAssertFalse(ResumablePolicy.isWiFiOnly(contentType: "model/vnd.usdz+zip"))
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v: Bool
    init(_ v: Bool) { self.v = v }
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}
