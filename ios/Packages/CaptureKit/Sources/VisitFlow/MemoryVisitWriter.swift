import CaptureModels
import Foundation

/// A `VisitWriter` that keeps the visit in memory (files in a temp folder). For tests and SwiftUI previews only; the
/// app uses CaptureCore's `VisitSession`, which journals every change to disk first.
public final class MemoryVisitWriter: VisitWriter {
    public private(set) var draft: VisitDraft
    public private(set) var applied: [VisitChange] = []
    public let folder: URL
    /// Set to make the next `apply` fail (to test error paths).
    public var failNext: Error?

    public init(_ draft: VisitDraft, folder: URL? = nil) {
        self.draft = draft
        self.folder = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("visit-\(draft.visitID)")
    }

    public func apply(_ change: VisitChange) throws {
        if let e = failNext { failNext = nil; throw e }
        var d = draft
        try change.apply(to: &d)
        draft = d
        applied.append(change)
    }

    public func saveFile(_ data: Data, at relativePath: String) throws {
        let u = fileURL(relativePath)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u, options: .atomic)
    }

    public func importFile(from url: URL, to relativePath: String) throws {
        try saveFile(Data(contentsOf: url), at: relativePath)
    }

    public func fileURL(_ relativePath: String) -> URL { folder.appendingPathComponent(relativePath) }
}

/// Keeps visits in memory. For tests and previews.
public final class MemoryVisitRepository: VisitRepository {
    public private(set) var writers: [String: MemoryVisitWriter] = [:]
    public init() {}
    public func create(_ draft: VisitDraft) throws -> VisitWriter {
        let w = MemoryVisitWriter(draft)
        writers[draft.visitID] = w
        return w
    }
    public func open(visitID: String) throws -> VisitWriter {
        guard let w = writers[visitID] else { throw ServerError(code: .visitNotFound) }
        return w
    }
}
