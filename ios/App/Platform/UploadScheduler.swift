#if os(iOS)
import CaptureCore
import Foundation
import Network

// NEEDS DEVICE TEST: airplane mode on/off, Wi-Fi to cellular hand-over and the retry timer have not been run on a
// device. Only compiled on macOS CI.
//
// Starts the upload queue at launch, whenever the network comes back (NWPathMonitor), and when the next retry is due.

final class ConnectivityMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.prostructengineering.sitecapture.network")
    private let lock = NSLock()
    private var online = false
    private let onOnline: @Sendable () -> Void

    /// `onOnline` runs each time the device goes from offline to online.
    init(onOnline: @escaping @Sendable () -> Void) { self.onOnline = onOnline }

    var isOnline: Bool { lock.lock(); defer { lock.unlock() }; return online }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let nowOnline = path.status == .satisfied
            self.lock.lock()
            let cameBack = nowOnline && !self.online
            self.online = nowOnline
            self.lock.unlock()
            if cameBack { self.onOnline() }
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }
}

@MainActor
final class UploadScheduler {
    private let queue: UploadQueue
    private var monitor: ConnectivityMonitor?
    private var timer: Timer?

    /// What one run does. Default: run the queue. The app passes the upload coordinator's run, which also queues
    /// sealed visits whose package was never built and refreshes the server status used by "Free up space".
    private let run: @Sendable (Bool) async -> Void

    init(queue: UploadQueue, run: (@Sendable (Bool) async -> Void)? = nil) {
        self.queue = queue
        self.run = run ?? { ignoring in _ = await queue.runAll(ignoringBackoff: ignoring) }
    }

    /// Call once at launch.
    func start() {
        let m = ConnectivityMonitor { [weak self] in
            Task { @MainActor in self?.kick(ignoringBackoff: true) }
        }
        m.start()
        monitor = m
        kick(ignoringBackoff: false)
    }

    /// Run the queue now (e.g. after sealing a visit or signing in again).
    func kick(ignoringBackoff: Bool) {
        let run = self.run
        Task { @MainActor in
            await run(ignoringBackoff)
            await self.scheduleNextRetry()
        }
    }

    private func scheduleNextRetry() async {
        timer?.invalidate()
        timer = nil
        guard let next = await queue.nextWake() else { return }
        let delay = max(1, next.timeIntervalSinceNow)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.kick(ignoringBackoff: false) }
        }
    }
}
#endif
