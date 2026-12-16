import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The C rename(2), named so it doesn't clash with `FileSystem.rename`.
private func posixRename(_ a: String, _ b: String) -> Int32 {
    #if canImport(Darwin)
    return Darwin.rename(a, b)
    #else
    return Glibc.rename(a, b)
    #endif
}

/// Every disk operation CaptureCore does goes through this protocol, so tests can inject faults
/// ("crash" after N bytes, failing fsync, disk full). `fsync` = ask the OS to put the bytes on the flash chip
/// before returning, so a power loss or crash cannot lose them.
public protocol FileSystem: Sendable {
    func fileExists(_ url: URL) -> Bool
    func isDirectory(_ url: URL) -> Bool
    /// Creates the folder and any missing parents. No error if it exists.
    func createDirectory(_ url: URL) throws
    /// Names (not paths) of the entries in a folder, sorted.
    func contentsOfDirectory(_ url: URL) throws -> [String]
    func read(_ url: URL) throws -> Data
    func size(_ url: URL) throws -> Int64
    /// Create or replace the file, write every byte, fsync. Not atomic on its own: use `writeAtomically`.
    func writeAndSync(_ data: Data, to url: URL) throws
    /// Append to the end of the file (created if missing) and fsync.
    func appendAndSync(_ data: Data, to url: URL) throws
    /// Copy a file's bytes to a new file and fsync the copy.
    func copyAndSync(from source: URL, to destination: URL) throws
    /// Rename (replacing the destination). A rename is all-or-nothing. Then fsync the destination's folder.
    func rename(_ source: URL, to destination: URL) throws
    /// Remove a file or a folder tree. No error if missing.
    func remove(_ url: URL) throws
    /// Cut a file to `length` bytes and fsync.
    func truncate(_ url: URL, to length: Int64) throws
    /// Read a file in chunks (for hashing large files without loading them whole).
    func readChunks(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Void) throws
}

public extension FileSystem {
    /// Write to a temp file in `tempDirectory`, fsync, then rename into place. Readers see the old file or the new
    /// one, never half of it.
    func writeAtomically(_ data: Data, to url: URL, tempDirectory: URL) throws {
        try createDirectory(tempDirectory)
        try createDirectory(url.deletingLastPathComponent())
        let tmp = tempDirectory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try writeAndSync(data, to: tmp)
            try rename(tmp, to: url)
        } catch {
            try? remove(tmp)
            throw error
        }
    }

    /// Every file under `url`, as paths relative to it ("photos/IMG_001.jpg"), sorted.
    func allFiles(under url: URL) throws -> [String] {
        guard isDirectory(url) else { return [] }
        var out: [String] = []
        func walk(_ dir: URL, _ prefix: String) throws {
            for name in try contentsOfDirectory(dir) {
                let child = dir.appendingPathComponent(name)
                let rel = prefix.isEmpty ? name : "\(prefix)/\(name)"
                if isDirectory(child) { try walk(child, rel) } else { out.append(rel) }
            }
        }
        try walk(url, "")
        return out.sorted()
    }
}

/// A disk error with the OS error number. `isDiskFull` is true for "no space left".
public struct FileSystemError: Error, Equatable, CustomStringConvertible, Sendable {
    public var operation: String
    public var errorNumber: Int32
    public var path: String
    public init(operation: String, errorNumber: Int32, path: String) {
        self.operation = operation; self.errorNumber = errorNumber; self.path = path
    }
    public var isDiskFull: Bool { errorNumber == ENOSPC || errorNumber == EDQUOT }
    public var description: String { "\(operation) failed (errno \(errorNumber))" }
}

/// The real disk, through POSIX calls (open/write/fsync/rename), so durability is explicit.
public struct RealFileSystem: FileSystem {
    public init() {}

    private func fail(_ op: String, _ url: URL) -> FileSystemError {
        FileSystemError(operation: op, errorNumber: errno, path: url.path)
    }

    public func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    public func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    public func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func contentsOfDirectory(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    public func read(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    public func size(_ url: URL) throws -> Int64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    private static func fullSync(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        // On Apple devices fsync only reaches the drive's cache; F_FULLFSYNC reaches the flash.
        if fcntl(fd, F_FULLFSYNC) == 0 { return 0 }
        #endif
        return fsync(fd)
    }

    private func writeAll(_ fd: Int32, _ data: Data, _ url: URL) throws {
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let base = buf.baseAddress else { return }
            var offset = 0
            while offset < buf.count {
                let n = write(fd, base + offset, buf.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw fail("write", url)
                }
                offset += n
            }
        }
    }

    private func writeSynced(_ data: Data, to url: URL, flags: Int32) throws {
        let fd = open(url.path, flags, 0o644)
        guard fd >= 0 else { throw fail("open", url) }
        defer { close(fd) }
        try writeAll(fd, data, url)
        guard Self.fullSync(fd) == 0 else { throw fail("fsync", url) }
    }

    public func writeAndSync(_ data: Data, to url: URL) throws {
        try writeSynced(data, to: url, flags: O_WRONLY | O_CREAT | O_TRUNC)
    }

    public func appendAndSync(_ data: Data, to url: URL) throws {
        try writeSynced(data, to: url, flags: O_WRONLY | O_CREAT | O_APPEND)
    }

    public func copyAndSync(from source: URL, to destination: URL) throws {
        let fd = open(destination.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw fail("open", destination) }
        defer { close(fd) }
        try readChunks(source, chunkSize: 1 << 20) { try writeAll(fd, $0, destination) }
        guard Self.fullSync(fd) == 0 else { throw fail("fsync", destination) }
    }

    public func rename(_ source: URL, to destination: URL) throws {
        guard posixRename(source.path, destination.path) == 0 else { throw fail("rename", source) }
        // Make the rename itself durable: fsync the folder that holds the new name.
        let dir = destination.deletingLastPathComponent()
        let fd = open(dir.path, O_RDONLY)
        if fd >= 0 { _ = fsync(fd); close(fd) }
    }

    public func remove(_ url: URL) throws {
        guard fileExists(url) else { return }
        try FileManager.default.removeItem(at: url)
    }

    public func truncate(_ url: URL, to length: Int64) throws {
        let fd = open(url.path, O_WRONLY)
        guard fd >= 0 else { throw fail("open", url) }
        defer { close(fd) }
        guard ftruncate(fd, off_t(length)) == 0 else { throw fail("truncate", url) }
        guard Self.fullSync(fd) == 0 else { throw fail("fsync", url) }
    }

    public func readChunks(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while true {
            let chunk = handle.readData(ofLength: chunkSize)
            if chunk.isEmpty { break }
            try body(chunk)
        }
    }
}

/// Checks a package-relative path ("photos/IMG_001.jpg") so nothing can be written outside the visit folder.
/// Same rule as the server's `packagePathProblem` (server/src/visits/manifest.ts), so the app never stores a file the
/// server would refuse (B6 app review, AS-2): only A-Z a-z 0-9 _ - . and /, at most 300 characters, names at most
/// 120, no empty, "." or ".." names, never manifest.json (written by the server), never inside a .tmp folder.
/// Both checks ignore letter case: on a case-insensitive disk (APFS) "MANIFEST.json" is manifest.json.
public enum RelativePath {
    public static let maxLength = 300
    public static let maxNameLength = 120

    public static func isValid(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty && path.utf8.count <= maxLength && path.lowercased() != "manifest.json"
            && path.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_-./".unicodeScalars.contains($0)) }
            && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= maxNameLength && $0.lowercased() != ".tmp" }
    }

    public static func validate(_ path: String) throws {
        guard isValid(path) else { throw StoreError.invalidPath(path) }
    }
}
