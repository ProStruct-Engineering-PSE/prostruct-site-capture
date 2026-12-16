#if os(iOS)
import CaptureCore
import CaptureModels
import Foundation

// NEEDS DEVICE TEST: background uploads (app in background, force-quit, relaunch by iOS) have not been run on a
// device. Only compiled on macOS CI.
//
// Uploads the package files with a background URLSession, so PUTs continue while the app is closed. Our own server
// calls (register, upload URLs, verify, finalize, status) go through the foreground client of HTTPUploadTransport:
// background sessions only run upload/download tasks.
//
// App wiring (Agent C, AppShell): keep one instance for the app's lifetime, and forward
// `application(_:handleEventsForBackgroundURLSession:completionHandler:)` (via @UIApplicationDelegateAdaptor) to
// `handleEvents(forSessionIdentifier:completionHandler:)`. Set `onRelaunchCompletion` to call
// `UploadQueue.reconcile(visitID:path:outcome:)`.
final class BackgroundUploadTransport: NSObject, UploadTransport, URLSessionDataDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.prostructengineering.sitecapture.upload"

    private let api: HTTPUploadTransport
    private let policy: TransportPolicy
    private var session: URLSession!
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<HTTPResponse, Error>] = [:]
    private var bodies: [Int: Data] = [:]
    private var systemCompletionHandler: (() -> Void)?

    /// A task finished with nobody waiting for it (iOS relaunched the app for it). `outcome` nil = it failed.
    var onRelaunchCompletion: (@Sendable (_ visitID: String, _ path: String, _ outcome: PutOutcome?) -> Void)?
    /// Bytes sent so far, for the progress bar (`UploadQueue.reportProgress`).
    var onProgress: (@Sendable (_ visitID: String, _ path: String, _ sentBytes: Int64) -> Void)?

    init(baseURL: URL, appVersion: String, policy: TransportPolicy,
         accessToken: @escaping @Sendable () async -> String?) {
        api = HTTPUploadTransport(baseURL: baseURL, appVersion: appVersion, policy: policy, accessToken: accessToken)
        self.policy = policy
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true  // photos, scans, audio and JSON go on any network (v1)
        config.timeoutIntervalForResource = 24 * 60 * 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    // MARK: UploadTransport (server calls in the foreground)

    func registerVisit(_ request: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        try await api.registerVisit(request)
    }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try await api.requestUploadURLs(visitID: visitID, files: files)
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        try await api.verify(visitID: visitID, paths: paths)
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try await api.finalize(visitID: visitID, manifest: manifest)
    }
    func status(visitID: String) async throws -> RemoteVisitStatus { try await api.status(visitID: visitID) }

    // MARK: PUT in the background session

    private static func describe(visitID: String, path: String) -> String { "\(visitID)\n\(path)" }
    private static func parse(_ description: String?) -> (String, String)? {
        guard let parts = description?.split(separator: "\n", maxSplits: 1), parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        // Release: only https upload targets (security review AS-3).
        guard let dest = URL(string: target.url), policy.allows(dest) else { throw ServerError(code: .uploadUrlExpired) }
        var request = URLRequest(url: dest)
        request.httpMethod = target.method
        for (k, v) in target.headers { request.setValue(v, forHTTPHeaderField: k) }  // exactly the signed headers
        let task = session.uploadTask(with: request, fromFile: url)
        task.taskDescription = Self.describe(visitID: visitID, path: target.path)
        let response: HTTPResponse = try await withCheckedThrowingContinuation { cont in
            lock.lock()
            waiting[task.taskIdentifier] = cont
            lock.unlock()
            task.resume()
        }
        return try HTTPUploadTransport.putOutcome(response)
    }

    /// Descriptions ("visit id\npath") of uploads still running in the background session, e.g. after a relaunch.
    func runningUploads() async -> [(visitID: String, path: String)] {
        await withCheckedContinuation { cont in
            session.getAllTasks { tasks in
                cont.resume(returning: tasks.filter { $0.state == .running }.compactMap { Self.parse($0.taskDescription) }
                    .map { (visitID: $0.0, path: $0.1) })
            }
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
        bodies[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if case let (visitID, path)? = Self.parse(task.taskDescription) { onProgress?(visitID, path, totalBytesSent) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = waiting.removeValue(forKey: task.taskIdentifier)
        let body = bodies.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        let result: Result<HTTPResponse, Error>
        if let http = task.response as? HTTPURLResponse, error == nil {
            result = .success(HTTPResponse(status: http.statusCode, body: body))
        } else {
            result = .failure(ServerError(code: .uploadNetwork))
        }
        if let cont {
            cont.resume(with: result)
        } else if case let (visitID, path)? = Self.parse(task.taskDescription) {
            // Finished while the app was not waiting (relaunched by iOS): hand the result to the queue.
            let outcome = (try? result.get()).flatMap { try? HTTPUploadTransport.putOutcome($0) }
            onRelaunchCompletion?(visitID, path, outcome)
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
