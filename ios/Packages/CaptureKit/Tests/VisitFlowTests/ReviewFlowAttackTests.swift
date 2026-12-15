import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// R-02 (review agent F): attacks on the screens' logic: upload coordinator, token refresh, plan gen question forms.
// testFixed_... tests expose a real bug and fail until it is fixed (see the review report).

/// Our server's refresh rule (server/src/auth/sessions.ts): a refresh token works once; using it again revokes the
/// whole family, so every later refresh fails too.
actor RotatingRefreshServer {
    var used: Set<String> = []
    var revoked = false
    var calls = 0
    var n = 0
    let engineer = EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)")
    func refresh(_ token: String) async throws -> SessionTokens {
        calls += 1
        if revoked || used.contains(token) { revoked = true; throw ServerError(code: .authSessionExpired) }
        used.insert(token)
        try await Task.sleep(nanoseconds: 50_000_000)   // the network round trip
        n += 1
        return SessionTokens(accessToken: "a\(n + 1)", accessExpiresAt: "2026-12-18T18:00:00Z", refreshToken: "r-a\(n + 1)",
                             refreshExpiresAt: "2027-01-17T00:00:00Z", engineer: engineer)
    }
}

final class ReviewFlowAttackTests: XCTestCase {
    var root: URL!
    override func setUp() { root = FileManager.default.temporaryDirectory.appendingPathComponent("review-flow-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: token refresh

    /// Two calls need a token at the same moment near expiry (the upload queue and the project list, or log
    /// shipping). TokenProvider is an actor, but actors are re-entrant at `await`: both calls send the SAME refresh
    /// token. The server treats the second as a stolen-token replay and revokes the family: the engineer is signed out
    /// and every upload stops with "Sign in to upload".
    func testFixed_concurrentTokenRequestsRefreshOnlyOnce() async throws {
        let engineer = EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)")
        let store = MemoryTokenStore(SessionTokens(accessToken: "a1", accessExpiresAt: "2026-12-18T17:01:00Z", refreshToken: "r-a1",
                                                   refreshExpiresAt: "2027-01-15T00:00:00Z", engineer: engineer))
        let server = RotatingRefreshServer()
        let now = Timestamps.date("2026-12-18T17:00:00Z")!
        let p = TokenProvider(tokens: store, now: { now }) { try await server.refresh($0) }
        async let t1 = p.accessToken()
        async let t2 = p.accessToken()
        let (a, b) = await (t1, t2)
        let calls = await server.calls
        let revoked = await server.revoked
        XCTAssertEqual(calls, 1, "one refresh for both callers")
        XCTAssertFalse(revoked, "the session family was revoked by our own app")
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
    }

    // MARK: upload coordinator

    func sealedSession(_ store: VisitStore) throws -> VisitSession {
        let session = try store.create(try flowSampleDraft())
        for path in try flowSampleBinaries() { try session.importFile(from: flowRepoSample.appendingPathComponent(path), to: path) }
        return session
    }

    /// Sealing twice quickly: the second seal is refused, and many concurrent "queue it" calls build ONE package and
    /// one queue; the upload then completes.
    func testSealingTwiceQuicklyBuildsOnePackage() async throws {
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        let transport = FakeBucketTransport(bucket: root.appendingPathComponent("bucket"))
        let queue = UploadQueue(store: store, transport: transport)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: transport)
        let session = try sealedSession(store)
        let writer = coordinator.writer(for: session)
        try writer.apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
        XCTAssertThrowsError(try writer.apply(.seal(endedAt: "2026-12-18T18:01:01Z")))
        try await withThrowingTaskGroup(of: Bool.self) { g in
            for _ in 0..<8 { g.addTask { try await coordinator.queueIfReady(session) } }
            for try await ok in g { XCTAssertTrue(ok) }
        }
        let pkgRoot = session.visitFolder.appendingPathComponent("package")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: pkgRoot.path), [session.visitID])
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .uploaded)
    }

    /// The app is killed right after the seal was journaled, before SealingWriter's background task built the package
    /// (or the build failed: disk full). After relaunch nothing ever builds and queues it: `queueIfReady` is called
    /// only from SealingWriter.apply(.seal / .linkProject), and the launch path only runs the queue. The visit shows
    /// "Saved on iPad" forever and never uploads; it cannot be sealed again.
    func testFixed_sealedVisitWhosePackageWasNeverBuiltIsQueuedAfterRelaunch() async throws {
        let visits = root.appendingPathComponent("Visits")
        let session = try sealedSession(VisitStore(root: visits))
        try session.apply(.seal(endedAt: "2026-12-18T18:01:00Z"))   // journaled; the app dies before the build task

        // Relaunch: what LiveSystem.start() + UploadScheduler do (run the queue), and the coordinator's own runAll.
        let store = VisitStore(root: visits)
        let transport = FakeBucketTransport(bucket: root.appendingPathComponent("bucket"))
        let queue = UploadQueue(store: store, transport: transport)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: transport)
        _ = try store.open(visitID: session.visitID)
        await queue.runAll(ignoringBackoff: true)
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .uploaded, "sealed visit never queued")
    }

    // MARK: wall types

    /// "Wall types are measured once at an opening and applied to every wall of that type." Re-measuring a type
    /// through its form changes only the type: walls keep the old thickness (WallTypes.changesAfterTypeUpdate exists
    /// but nothing calls it). The seal is then blocked with "thickness_in differs from its type" for every wall of the
    /// type, and the engineer has to reopen and save each wall by hand.
    func testFixed_remeasuredWallTypeIsAppliedToEveryWallOfThatType() throws {
        let w = MemoryVisitWriter(try flowSampleDraft())
        let type = try XCTUnwrap(w.draft.floorplan.wallTypes.first)
        let walls = w.draft.floorplan.walls.filter { $0.values.wallTypeID == type.id }
        XCTAssertGreaterThan(walls.count, 1)
        var f = WallTypeForm(editing: type)
        f.thicknessIn.value = (type.values.thicknessIn ?? 5) + 0.75
        try FormSaver(writer: w, engineerID: "ENG-0007").save(f)
        let newT = w.draft.floorplan.wallTypes.first { $0.id == type.id }?.values.thicknessIn
        XCTAssertEqual(newT, (type.values.thicknessIn ?? 5) + 0.75)
        for wall in w.draft.floorplan.walls where wall.values.wallTypeID == type.id {
            XCTAssertEqual(wall.values.thicknessIn, newT, "\(wall.id) kept the old thickness")
        }
    }

    // MARK: plan gen questions

    /// An answer type the app doesn't know is shown as plain text and never dropped. But when it lists fields other
    /// than "value", the plain-text form writes only "value", and the answer rule then demands the listed fields: the
    /// question can only be closed as "can't answer", never with the engineer's actual answer.
    func testFixed_unknownAnswerTypeWithOwnFieldsCanBeAnswered() throws {
        let qs = questionSet(withExtra: """
            {"key": "stage1:Q9", "question": "Describe the condition of the existing sill plate and its anchorage.",
             "step": 2, "step_name": "Existing building and site", "who_can_answer": "site visit",
             "answer_type": "condition_report", "answer_fields": ["condition", "anchorage"], "choices": null,
             "assumed_now": null, "photo_required": false}
            """)
        let q9 = try XCTUnwrap(qs.questions.first { $0.key == "stage1:Q9" })
        var m = QuestionFormModel(question: q9)
        XCTAssertTrue(m.isUnknownType)
        XCTAssertFalse(m.fields.isEmpty, "shown as plain text")
        for i in m.fields.indices { m.fields[i].text = "Sill plate sound, bolts every 6 ft" }
        XCTAssertNoThrow(try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:20:00Z"),
                         "the engineer's plain-text answer is refused")
    }

    /// assumed_now must never be COPIED into the answer, but an engineer who independently finds the same thing must
    /// be able to say so. When plan gen's assumption is exactly one of the choices, picking that choice is refused
    /// ("assumed_now must never be copied into the answer"): the true answer can't be given.
    func testFixed_answerThatMatchesTheAssumptionCanBeGiven() throws {
        let qs = questionSet(withExtra: """
            {"key": "stage1:Q8", "question": "Is there a crawl space under the kitchen?",
             "step": 2, "step_name": "Existing building and site", "who_can_answer": "site visit",
             "answer_type": "yes_no", "answer_fields": ["value"], "choices": ["Yes", "No"],
             "assumed_now": "Yes", "photo_required": false}
            """)
        let q8 = try XCTUnwrap(qs.questions.first { $0.key == "stage1:Q8" })
        var m = QuestionFormModel(question: q8)
        XCTAssertNil(m.assumedNowVisible, "hidden before answering")
        m.choice = "Yes"
        XCTAssertNoThrow(try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:20:00Z"))
    }

    /// The re-check prompt compares a chosen value with plan gen's assumption using only the text before the first
    /// comma. Choices that share that start ("Perpendicular to the wall, resting on it" vs "... passing over it") are
    /// treated as the same, so a different answer gets no re-check.
    func testFixed_choiceThatDiffersAfterACommaAsksForRecheck() throws {
        let qs = questionSet(withExtra: """
            {"key": "stage1:Q7", "question": "Which way do the ceiling joists run above the hall wall?",
             "step": 2, "step_name": "Existing building and site", "who_can_answer": "site visit",
             "answer_type": "choice", "answer_fields": ["value"],
             "choices": ["Parallel to the wall", "Perpendicular to the wall, resting on it", "Perpendicular to the wall, passing over it"],
             "assumed_now": "Perpendicular to the wall, passing over it", "photo_required": false}
            """)
        let q7 = try XCTUnwrap(qs.questions.first { $0.key == "stage1:Q7" })
        let a = SiteAnswer(key: q7.key, question: q7.question, elementIDs: [], answer: ["value": .string("Perpendicular to the wall, resting on it")],
                           method: .seen, photos: [], answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:20:00Z")
        XCTAssertEqual(a.differsFromAssumption(q7), true)
    }

    /// Only "site visit" questions are shown; none is dropped; the exact key, text and question_set_id come back; the
    /// app works with no questions at all.
    func testOnlySiteVisitQuestionsAndNoneDropped() throws {
        let qs = questionSet(withExtra: """
            {"key": "stage1:Q6", "question": "What is the owner's budget?", "step": 1, "step_name": "Scope",
             "who_can_answer": "client", "answer_type": "text", "answer_fields": ["value"], "choices": null,
             "assumed_now": null, "photo_required": false}
            """)
        XCTAssertEqual(qs.siteVisitQuestions.map(\.key), ["stage1:Q1", "stage1:Q2", "stage1:Q3", "stage1:Q4", "stage1:Q5"])
        XCTAssertFalse(qs.siteVisitQuestions.contains { $0.key == "stage1:Q6" })
        var d = try flowSampleDraft()
        d.questions = nil
        d.answers = []
        let f = PackageAssembler.siteAnswersFile(d)
        XCTAssertNil(f.questionSetID)
        XCTAssertEqual(f.answers, [])
        let withQs = PackageAssembler.siteAnswersFile(try flowSampleDraft())
        XCTAssertEqual(withQs.questionSetID, "QS-0000000001-001")
        XCTAssertEqual(withQs.projectNumber, "0000000001")
    }
}

private let flowRepoSample: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
