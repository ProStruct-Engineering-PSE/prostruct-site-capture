#if os(iOS)
import CaptureCore
import CaptureModels
import Foundation

// V-B7 (Agent B): resumable uploads of large files (videos, big meshes) in chunks, with a background URLSession, so
// chunks keep going while the app is in the background (docs/V2_ARCHITECTURE.md §7). NEEDS DEVICE TEST: background
// chunk uploads, relaunch by iOS, Wi-Fi drop mid-chunk, the 308 answer through URLSession. Only compiled on the macOS
// CI runner; the algorithm (offsets, retries, session expiry, Wi-Fi rule) is CaptureKit's UploadQueue, tested on Linux.
//
// - Our server's calls (start, status, cancel) and the "how far?" query go through CaptureCore's foreground
//   `HTTPUploadTransport` (background sessions only run upload/download tasks).
// - A background session can only upload from a file, so each chunk is copied to
//   `<visit>/upload/chunks/<upload id>-<offset>-<uuid>.part` (a unique name per attempt, so a late answer for an old
//   attempt never deletes a newer upload's chunk), uploaded with `Content-Range: bytes a-b/total`, and deleted after
//   the answer. A short read of the local file is UPLOAD_FILE_MISSING, so the queue checks the file's digest.
// - The answer is read by CaptureCore's `HTTPUploadTransport.chunkOutcome(status:rangeHeader:body:)`, the same pure
//   function as the foreground transport (review C): 308 + Range → committed; 200/201 → complete; 404/410 → gone;
//   400 BadDigest / 412 → UPLOAD_CHECKSUM_MISMATCH; other answers → STORAGE_UNAVAILABLE. Only a failed request
//   (no answer) is UPLOAD_NETWORK. The offset always comes from storage (UploadQueue).
// - Wi-Fi rule: the queue only sends a video chunk on Wi-Fi, or on cellular once the engineer allowed it. The request
//   also sets `allowsExpensiveNetworkAccess = false` for a video chunk sent on Wi-Fi, so iOS holds it rather than
//   switching it to cellular half-way. The session URL is a secret: never logged.

final class BackgroundChunkTransport: NSObject, ResumableTransport, URLSessionDataDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.prostructengineering.sitecapture.chunks"

    private let api: HTTPUploadTransport
    private let policy: TransportPolicy
    private let network: NetworkStatusSource
    private let fallbackChunks: URL
    private var session: URLSession!
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<HTTPURLResponse, Error>] = [:]
    /// Response bodies by task (storage's error XML, e.g. BadDigest), capped at 64 KB.
    private var bodies: [Int: Data] = [:]
    private var systemCompletionHandler: (() -> Void)?

    /// `fallbackChunks`: where chunks go when the file is not inside a visit's package folder.
    init(baseURL: URL, appVersion: String, policy: TransportPolicy, network: NetworkStatusSource, fallbackChunks: URL,
         accessToken: @escaping @Sendable () async -> String?) {
        api = HTTPUploadTransport(baseURL: baseURL, appVersion: appVersion, policy: policy, accessToken: accessToken)
        self.policy = policy
        self.network = network
        self.fallbackChunks = fallbackChunks
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true          // the queue applies the Wi-Fi rule per file
        config.timeoutIntervalForResource = 6 * 60 * 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    // MARK: our server (foreground)

    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        try await api.startResumable(visitID: visitID, file: file)
    }

    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        try await api.resumableStatus(visitID: visitID, uploadID: uploadID)
    }

    func cancelResumable(visitID: String, uploadID: String) async throws {
        try await api.cancelResumable(visitID: visitID, uploadID: uploadID)
    }

    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome {
        try await api.queryOffset(session)
    }

    // MARK: chunks (background session)

    func putChunk(fileAt url: URL, range: Range<Int64>, session resumable: ResumableSession) async throws -> ChunkOutcome {
        // Release: https storage only (security review AS-3). A refused URL is treated as a session to renew.
        guard policy.allows(resumable.sessionURL) else { return .sessionGone }
        guard !range.isEmpty else { throw ServerError(code: .uploadNetwork) }
        let folder = Self.chunksFolder(for: url) ?? fallbackChunks
        let part = folder.appendingPathComponent(Self.partName(uploadID: resumable.uploadID, offset: range.lowerBound))
        try Self.copyChunk(of: url, range: range, to: part)
        defer { try? FileManager.default.removeItem(at: part) }

        var request = URLRequest(url: resumable.sessionURL)
        request.httpMethod = "PUT"
        request.setValue("bytes \(range.lowerBound)-\(range.upperBound - 1)/\(resumable.bytes)",
                         forHTTPHeaderField: "Content-Range")
        let isVideo = ResumablePolicy.isWiFiOnly(contentType: PackageFormat.contentType(forPath: resumable.path))
        // The queue already decided this chunk may go now (Wi-Fi, or cellular allowed by the engineer). On Wi-Fi, a
        // video chunk must not move to cellular half-way; on cellular it was allowed.
        request.allowsExpensiveNetworkAccess = !isVideo || network.current() == .metered
        let task = session.uploadTask(with: request, fromFile: part)
        task.taskDescription = part.path
        let response: HTTPURLResponse = try await withCheckedThrowingContinuation { cont in
            lock.lock()
            waiting[task.taskIdentifier] = cont
            lock.unlock()
            task.resume()
        }
        lock.lock()
        let body = bodies.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        return try HTTPUploadTransport.chunkOutcome(status: response.statusCode,
                                                    rangeHeader: response.value(forHTTPHeaderField: "Range"), body: body)
    }

    /// A unique file name per attempt: upload ID (letters and digits only), offset and a random part.
    static func partName(uploadID: String, offset: Int64) -> String {
        let id = String(uploadID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.prefix(40))
        return "\(id.isEmpty ? "upload" : id)-\(offset)-\(UUID().uuidString).part"
    }

    /// `<visit>/upload/chunks/` for a file inside `<visit>/package/...`, else nil.
    static func chunksFolder(for file: URL) -> URL? {
        var dir = file.deletingLastPathComponent()
        while dir.pathComponents.count > 1 {
            if dir.lastPathComponent == "package" {
                return dir.deletingLastPathComponent().appendingPathComponent("upload/chunks", isDirectory: true)
            }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// Reading the package file fails (missing, or shorter than the manifest says) → UPLOAD_FILE_MISSING, so the queue
    /// compares the file with the manifest (PACKAGE_INVALID if it changed). Writing the copy fails → STORE_WRITE_FAILED.
    static func copyChunk(of file: URL, range: Range<Int64>, to part: URL) throws {
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            data = try handle.read(upToCount: range.count) ?? Data()
        } catch {
            throw ServerError(code: .uploadFileMissing)
        }
        guard data.count == range.count else { throw ServerError(code: .uploadFileMissing) }
        do {
            try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: part, options: .atomic)
        } catch {
            throw ServerError(code: .storeWriteFailed)
        }
    }

    /// From the app delegate's `application(_:handleEventsForBackgroundURLSession:completionHandler:)`.
    func handleEvents(forSessionIdentifier identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else { return }
        lock.lock()
        systemCompletionHandler = completionHandler
        lock.unlock()
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        var body = bodies[dataTask.taskIdentifier] ?? Data()
        if body.count < 64 * 1024 { body.append(data.prefix(64 * 1024 - body.count)) }
        bodies[dataTask.taskIdentifier] = body
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = waiting.removeValue(forKey: task.taskIdentifier)
        if cont == nil { bodies[task.taskIdentifier] = nil }
        lock.unlock()
        if let http = task.response as? HTTPURLResponse, error == nil {
            cont?.resume(returning: http)
        } else {
            cont?.resume(throwing: ServerError(code: .uploadNetwork))
        }
        if cont == nil, let path = task.taskDescription {
            // Finished while nobody waited (iOS relaunched the app): drop the chunk copy. The queue asks storage for
            // the offset on its next run, so nothing else is needed.
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let handler = systemCompletionHandler
        systemCompletionHandler = nil
        lock.unlock()
        DispatchQueue.main.async { handler?() }
    }
}
#endif
