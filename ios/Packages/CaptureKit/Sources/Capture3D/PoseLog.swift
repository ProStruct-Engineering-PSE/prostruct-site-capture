import CaptureCore
import CaptureModels
import Foundation

// V-02 pose log (docs/PACKAGE_SCHEMA.md §7.5, decision D-25): video/VID-n.poses.jsonl, one JSON object per line, one
// line per video frame actually written, in order. Append-only so a crash loses at most the unflushed rows; a torn
// last line is dropped when the log is read back.

public enum PoseLogError: Error, Equatable, Sendable {
    /// Row `i` does not follow the previous row (expected index given).
    case indexGap(expected: Int, got: Int)
    /// t_s must rise (seconds since the first frame).
    case timeNotRising(Int)
    /// transform_m null without a null_reason, or not 16 numbers.
    case badRow(Int)
    case closed
}

/// Appends rows while a video records. Not thread-safe: call from the one queue that appends frames.
public final class PoseLogWriter {
    public static let flushEveryRows = 30
    private let url: URL
    private let fs: FileSystem
    private var buffer = Data()
    private var buffered = 0
    private var lastIndex: Int?
    private var lastT: Double?
    private var isClosed = false
    /// Rows accepted so far, including rows that were already in the file when it was opened.
    public private(set) var rowsWritten: Int = 0

    /// Creates the file, or continues an existing one (a torn last line is cut off first).
    public init(url: URL, fileSystem: FileSystem) throws {
        self.url = url; self.fs = fileSystem
        try fileSystem.createDirectory(url.deletingLastPathComponent())
        if fileSystem.fileExists(url) {
            let parsed = try PoseLog.parse(fileSystem.read(url))
            if parsed.tornTail { try fileSystem.truncate(url, to: Int64(parsed.goodLength)) }
            lastIndex = parsed.rows.last?.i
            lastT = parsed.rows.last?.tS
            rowsWritten = parsed.rows.count
        } else {
            try fileSystem.writeAndSync(Data(), to: url)
        }
    }

    /// One row per frame appended to the video. Refuses an index that is not previous + 1 (0 first), a t_s that
    /// does not rise, and a null transform without a reason.
    public func append(_ row: PoseRow) throws {
        guard !isClosed else { throw PoseLogError.closed }
        let expected = (lastIndex ?? -1) + 1
        guard row.i == expected else { throw PoseLogError.indexGap(expected: expected, got: row.i) }
        guard row.tS.isFinite, row.tS >= 0, lastT.map({ row.tS > $0 }) ?? true else {
            throw PoseLogError.timeNotRising(row.i)
        }
        if let t = row.transformM {
            guard t.count == 16, t.allSatisfy(\.isFinite) else { throw PoseLogError.badRow(row.i) }
        } else if !NullReason.isValid(row.nullReason) {
            throw PoseLogError.badRow(row.i)
        }
        buffer.append(PoseLog.encodeLine(row))
        buffered += 1
        lastIndex = row.i
        lastT = row.tS
        rowsWritten += 1
        if buffered >= Self.flushEveryRows { try flush() }
    }

    /// Write buffered rows and fsync.
    public func flush() throws {
        guard !buffer.isEmpty else { return }
        try fs.appendAndSync(buffer, to: url)
        buffer.removeAll(keepingCapacity: true)
        buffered = 0
    }

    public func close() throws {
        guard !isClosed else { return }
        try flush()
        isClosed = true
    }
}

public enum PoseLog {
    public static let notSavedReason = "Pose not saved before the app stopped"

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    /// Compact JSON + "\n".
    public static func encodeLine(_ row: PoseRow) -> Data {
        var d = (try? encoder.encode(row)) ?? Data()
        d.append(0x0A)
        return d
    }

    public static func read(url: URL, fileSystem: FileSystem) throws -> (rows: [PoseRow], tornTail: Bool) {
        let p = try parse(fileSystem.read(url))
        return (p.rows, p.tornTail)
    }

    /// Rows up to the first line that is unfinished or not a valid row; `goodLength` = bytes of that good prefix.
    static func parse(_ data: Data) throws -> (rows: [PoseRow], tornTail: Bool, goodLength: Int) {
        var rows: [PoseRow] = []
        var start = data.startIndex
        let decoder = JSONDecoder()
        while start < data.endIndex {
            guard let nl = data[start...].firstIndex(of: 0x0A) else { break }
            guard let row = try? decoder.decode(PoseRow.self, from: Data(data[start..<nl])) else { break }
            rows.append(row)
            start = nl + 1
        }
        let good = start - data.startIndex
        return (rows, good < data.count, good)
    }

    /// Make rows match the video's real frame count: drop extra rows; add not_available rows with null_reason
    /// "Pose not saved before the app stopped" for missing ones (t_s spaced at 1/fps after the last kept row).
    public static func reconcile(_ rows: [PoseRow], frameCount: Int, fps: Double) -> [PoseRow] {
        guard frameCount > 0 else { return [] }
        var out = Array(rows.prefix(frameCount))
        let step = fps > 0 && fps.isFinite ? 1 / fps : 1.0 / 30
        while out.count < frameCount {
            let i = out.count
            var t = (out.last?.tS).map { $0 + step } ?? 0
            t = (t * 10_000).rounded() / 10_000
            if let last = out.last?.tS, t <= last { t = last + 0.0001 }
            out.append(PoseRow(i: i, tS: t, tracking: .notAvailable, trackingReason: nil, transformM: nil,
                               nullReason: notSavedReason))
        }
        return out
    }

    /// Allowed difference between pose rows and frames: max(2, ceil(1%)). Same as the validator.
    public static func countTolerance(frameCount: Int) -> Int {
        max(2, (max(0, frameCount) + 99) / 100)
    }

    /// Replace a log with `rows` atomically (after `reconcile`, at recovery): temp file in the `.tmp` folder next to
    /// the target's folder, fsync, rename.
    public static func write(_ rows: [PoseRow], to url: URL, fileSystem: FileSystem) throws {
        var data = Data()
        for r in rows { data.append(encodeLine(r)) }
        try fileSystem.writeAtomically(data, to: url, tempDirectory: url.deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".tmp"))
    }
}
