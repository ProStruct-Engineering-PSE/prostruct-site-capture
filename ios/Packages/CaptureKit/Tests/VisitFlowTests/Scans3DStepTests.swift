import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class Scans3DStepTests: XCTestCase {
    let v1Steps: [VisitStep] = [.arrive, .building, .rooms, .wallTypes, .structure, .site, .utilities, .measurements,
                                .questions, .review]

    /// D-V2M-1: with the setting off, every mode's step plan is exactly the one before v2. With it on, "3D scans and
    /// video" is one more optional step in every mode: never numbered, never counted, never blocking.
    func testStepHiddenWithTheSettingOffAndOptionalInEveryModeWithItOn() {
        for mode in VisitMode.allCases {
            let off = VisitSteps.steps(for: mode), on = VisitSteps.steps(for: mode, v2Enabled: true)
            XCTAssertFalse(off.all.contains(.scans3D), mode.rawValue)
            XCTAssertEqual(on.required, off.required, "the numbered steps do not change (\(mode.rawValue))")
            XCTAssertEqual(on.optional.filter { $0 != .scans3D }, off.optional, mode.rawValue)
            XCTAssertTrue(on.optional.contains(.scans3D), mode.rawValue)
            XCTAssertNil(VisitSteps.position(of: .scans3D, in: mode))
            XCTAssertEqual(VisitSteps.positionTitle(of: .scans3D, in: mode), "Optional step")
        }
        XCTAssertEqual(VisitSteps.steps(for: .full).required, v1Steps)
        XCTAssertEqual(VisitSteps.progress(emptyDraft()).map(\.step), v1Steps, "default is without v2")
        let p = VisitSteps.progress(emptyDraft(), v2Enabled: true)
        XCTAssertEqual(p.map(\.step), v1Steps + [.scans3D])
        XCTAssertEqual(p.last?.optionalForMode, true)
        XCTAssertEqual(p.last?.state, .notStarted)
        XCTAssertEqual(VisitSteps.headline(p), VisitSteps.headline(VisitSteps.progress(emptyDraft())),
                       "the optional step is not counted in 'n of N steps done'")
        XCTAssertEqual(VisitSteps.headerBadge(.scans3D, in: emptyDraft()), .optional)
        XCTAssertEqual(VisitStep.scans3D.title, "3D scans and video")
        XCTAssertTrue(VisitStep.scans3D.sections.isEmpty)
        // No checklist item is moved into the v2 step.
        for i in DemoServerAPI.standardEntries(for: .remodel) { XCTAssertNotEqual(VisitStep.step(for: i), .scans3D, i.id) }
    }

    func testSettingAndDefaults() {
        // D-SPEC-2: on by default in Debug builds (Xcode, Expo preview) so the phone test covers it; off in Release
        // (TestFlight, App Store) until the v2 device tests pass.
        XCTAssertTrue(V2Features.enabledByDefault(debugBuild: true))
        XCTAssertFalse(V2Features.enabledByDefault(debugBuild: false))
        XCTAssertFalse(V2Features.releaseEnabledByDefault, "flip only when the v2 device tests pass (D-SPEC-2)")
        XCTAssertEqual(V2Settings().captureEnabled, V2Features.releaseEnabledByDefault)
        XCTAssertEqual(V2Features.userDefaultsKey, "v2CaptureEnabled")
        XCTAssertEqual(V2Features.toggleTitle, "3D scans and video", "plain words, no \"(v2 test)\"")
        XCTAssertEqual(try JSONDecoder().decode(V2Settings.self, from: JSONEncoder().encode(V2Settings(captureEnabled: false))),
                       V2Settings(captureEnabled: false))
        let info = SettingsInfo(appVersion: "0.2.0", appBuild: "1", signedIn: nil, isDebugBuild: true, diagnostics: nil,
                                v2CaptureEnabled: true)
        XCTAssertEqual(info.rows.last, .init(label: "3D scans and video", value: "On (test)"))
        let v1 = SettingsInfo(appVersion: "0.2.0", appBuild: "1", signedIn: nil, isDebugBuild: true, diagnostics: nil)
        XCTAssertFalse(v1.rows.contains { $0.label == "3D scans and video" })
    }

    func draftWithCaptures() -> VisitDraft {
        var d = emptyDraft()
        let tie = FrameTie(buildingID: "B-1", method: .referenceFrame,
                           transformM: [1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1], verticalTied: true,
                           residualIn: nil, referencePointCount: nil, viaFrameID: nil)
        d.scanFrames = ScanFramesFile(projectNumber: "0000000001", visitID: d.visitID, frames: [
            ScanFrameRecord(id: "SF-1", label: "Exterior", kind: .arSession, startedAt: "2026-12-18T17:50:00Z", toBuilding: tie),
            ScanFrameRecord(id: "SF-2", label: "Crawl space", kind: .arSession, startedAt: "2026-12-18T17:31:00Z",
                            toBuilding: nil, nullReasons: ["to_building": "Could not find reference points"]),
        ])
        func mesh(_ id: String, _ kind: MeshKind, _ frame: String?, _ start: String, _ end: String) -> MeshMeta {
            MeshMeta(id: id, kind: kind, label: "Made-up scan", usdzFile: "meshes/\(id).usdz", plyFile: "meshes/\(id).ply",
                     recordedBy: "ENG-0007", startedAt: start, endedAt: end, roomID: nil, checklistItemIDs: [],
                     scanFrameID: frame, thermalStateMax: .nominal, vertexCount: 4, faceCount: 4, hasClassification: false,
                     boundsM: MeshBounds(min: [0, 0, 0], max: [1, 1, 1]), coverage: nil, rangeLimitM: 5,
                     endedBecause: .stopped,
                     nullReasons: frame == nil ? ["coverage": "n/a", "scan_frame_id": "Saved without a frame"] : ["coverage": "n/a"])
        }
        d.meshes = [mesh("MESH-1", .exterior, "SF-1", "2026-12-18T17:50:00Z", "2026-12-18T17:56:00Z"),
                    mesh("MESH-2", .crawlspace, "SF-2", "2026-12-18T17:31:00Z", "2026-12-18T17:31:40Z"),
                    mesh("MESH-3", .attic, nil, "2026-12-18T17:40:00Z", "2026-12-18T17:44:20Z")]
        func video(_ id: String, _ dur: Double, continues: String?) -> VideoMeta {
            VideoMeta(id: id, file: "video/\(id).mov", poseLog: "video/\(id).poses.jsonl", recordedBy: "ENG-0007",
                      startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:12Z", roomID: nil, checklistItemIDs: [],
                      scanFrameID: "SF-1", thermalStateMax: .fair, widthPx: 1920, heightPx: 1440, fpsNominal: 30,
                      frameCount: Int(dur * 30), durationS: dur, codec: "hevc", hasAudio: false,
                      requested: VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30), intrinsics: nil,
                      endedBecause: .interrupted, continuesVideoID: continues, nullReasons: ["intrinsics": "n/a"])
        }
        d.videos = [video("VID-1", 72, continues: nil), video("VID-2", 45, continues: "VID-1"),
                    video("VID-3", 600, continues: "VID-2")]
        return d
    }

    func testStepRowsPlacementAndPlaceButton() {
        let m = Scans3DStepModel(draft: draftWithCaptures())
        XCTAssertEqual(m.startButtons, [.exterior, .attic, .crawlspace, .other])
        XCTAssertEqual(m.startButtons.map(Scans3DStepModel.startButtonTitle),
                       ["Scan exterior", "Scan attic", "Scan crawl space", "Scan other area"])
        XCTAssertEqual(Scans3DStepModel.screenTitle(.crawlspace), "Mesh scan: Crawl space")
        XCTAssertEqual(m.meshRows.map(\.title), ["MESH-1 · Exterior · 6 min", "MESH-2 · Crawl space · 40 s",
                                                 "MESH-3 · Attic · 4 min"])
        XCTAssertEqual(m.meshRows[0].placement, "Placed in building")
        XCTAssertFalse(m.meshRows[0].canPlace)
        XCTAssertEqual(m.meshRows[1].placement, "Not placed: Could not find reference points")
        XCTAssertTrue(m.meshRows[1].canPlace, "Place in building only when not placed")
        XCTAssertEqual(m.meshRows[2].placement, "Not placed: Saved without a frame")
        XCTAssertFalse(m.meshRows[2].canPlace, "no frame (no world map) to place it with")
        XCTAssertEqual(m.videoRows.map(\.title), ["VID-1 · 1 min 12 s · 1920 x 1440, 30 fps",
                                                  "VID-2 · 45 s · 1920 x 1440, 30 fps",
                                                  "VID-3 · 10 min · 1920 x 1440, 30 fps"])
        XCTAssertEqual(m.videoRows.map(\.part), [nil, "Part 2 of VID-1", "Part 3 of VID-1"])
        XCTAssertEqual(VisitSteps.progress(of: .scans3D, in: draftWithCaptures()).state, .done)
        XCTAssertEqual(VisitSteps.progress(of: .scans3D, in: emptyDraft()).state, .notStarted)
        XCTAssertEqual(VisitSteps.progress(of: .scans3D, in: emptyDraft()).missing, [])
    }

    func testUnsupportedDevice() {
        let m = Scans3DStepModel(draft: emptyDraft(), supported: false)
        XCTAssertEqual(m.startButtons, [])
        XCTAssertFalse(m.supported)
        XCTAssertEqual(Scans3DStepModel.unsupportedText,
                       "This iPad can't make 3D scans or video with position (it needs LiDAR).")
        XCTAssertEqual(Scans3DStepModel.meshSectionTitle, "Mesh scans")
        XCTAssertEqual(Scans3DStepModel.recordVideoButton, "Record video")
    }

    func testWaitingForWiFiText() {
        var d = emptyDraft()
        d.state = .sealed
        let source = MemoryUploadStatus()
        source.phases[d.visitID] = .uploading(percent: 40)
        source.waitingForWiFi[d.visitID] = 1_200_000_000
        let row = VisitList.row(d, source: source)
        XCTAssertEqual(row.statusText, "Uploading 40% · video waits for Wi-Fi")
        XCTAssertTrue(row.canUploadVideoOnCellular)
        XCTAssertEqual(row.waitingForWiFiBytes, 1_200_000_000)
        XCTAssertEqual(CellularVideo.buttonTitle, "Upload video on cellular")
        XCTAssertEqual(CellularVideo.confirmMessage(bytes: row.waitingForWiFiBytes),
                       "Send 1.2 GB of video over cellular? This may use your data plan.")
        XCTAssertEqual(CellularVideo.sizeText(300_000_000), "300 MB")
        XCTAssertEqual(CellularVideo.sendNow, "Send now"); XCTAssertEqual(CellularVideo.waitForWiFi, "Wait for Wi-Fi")
        // Nothing waiting: the v1 text, no button.
        source.waitingForWiFi[d.visitID] = 0
        let plain = VisitList.row(d, source: source)
        XCTAssertEqual(plain.statusText, "Uploading 40%")
        XCTAssertFalse(plain.canUploadVideoOnCellular)
        // Not sealed: never waiting.
        d.state = .inProgress
        source.waitingForWiFi[d.visitID] = 5
        XCTAssertEqual(VisitList.row(d, source: source).waitingForWiFiBytes, 0)
    }

    // MARK: cards (the step screen)

    func testCardsShowEveryCaptureOnceAndAreOptional() {
        let d = draftWithCaptures()
        let cards = StepTasks.groups(.scans3D, in: d).flatMap(\.tasks)
        XCTAssertEqual(cards.map(\.title), ["Outside of the house", "Attic", "Crawl space", "Another area", "Video"])
        XCTAssertTrue(cards.allSatisfy { !$0.required && $0.itemIDs.isEmpty })
        XCTAssertEqual(StepTasks.openCount(.scans3D, in: d), 0, "optional evidence never counts as left")
        let ids = cards.flatMap(\.records).map(\.id)
        XCTAssertEqual(ids.sorted(), (d.meshes.map(\.id) + d.videos.map(\.id)).sorted())
        let model = Scans3DStepModel(draft: d)
        let placeable = model.meshRows.filter(\.canPlace).map(\.id) + model.videoRows.filter(\.canPlace).map(\.id)
        for r in cards.flatMap(\.records) {
            XCTAssertEqual(r.placeFrameID != nil, placeable.contains(r.id), r.id)
            XCTAssertEqual(r.opens, placeable.contains(r.id), r.id)
            XCTAssertFalse(r.title.contains("MESH-") || r.title.contains("VID-"), r.title)
        }
    }

    /// With the 3D setting off, Next never leads to the hidden step. With it on, Next on a numbered step still goes to
    /// the next numbered step (optional steps are never in the way); in a full visit the step is reached from the step
    /// list, and from Next only among the optional steps.
    func testNextSkipsTheHiddenStep() {
        XCTAssertEqual(VisitStep.utilities.next(in: .full), .measurements)
        XCTAssertEqual(VisitStep.utilities.next(in: .full, v2Enabled: true), .measurements)
        XCTAssertEqual(VisitStep.scans3D.next(in: .full, v2Enabled: true), .review)
        XCTAssertNil(VisitStep.review.next(in: .full, v2Enabled: true))
        // Structure-only: optional steps rooms, wall types, utilities, 3D, tape checks, in the order of the visit.
        XCTAssertEqual(VisitStep.utilities.next(in: .structureOnly, v2Enabled: true), .scans3D)
        XCTAssertEqual(VisitStep.scans3D.next(in: .structureOnly, v2Enabled: true), .measurements)
        XCTAssertEqual(VisitStep.utilities.next(in: .structureOnly), .measurements)
    }
}
