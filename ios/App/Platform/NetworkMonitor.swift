#if os(iOS)
import CaptureCore
import Foundation
import Network

// V-B7 (Agent B): which kind of network the iPad is on, for the Wi-Fi rule (video uploads wait for Wi-Fi unless the
// engineer allowed cellular; docs/V2_ARCHITECTURE.md §7.4). NEEDS DEVICE TEST: Wi-Fi, cellular, personal hotspot,
// Low Data Mode and the hand-over between them have not been run on a device. Only compiled on the macOS CI runner.
//
// - Wi-Fi or wired Ethernet, not marked expensive and not in Low Data Mode → `.unmetered`
// - any other working network (cellular, a hotspot iOS marks expensive, Low Data Mode) → `.metered`
// - no network → `.none`

final class NetworkMonitor: NetworkStatusSource, @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.prostructengineering.sitecapture.network-kind")
    private let lock = NSLock()
    private var kind: NetworkKind = .none
    private var started = false

    /// Called (on a background queue) each time the iPad moves onto a different working network (for example cellular
    /// to Wi-Fi). The app then runs the queue with `ignoringBackoff: true`: a video waiting for Wi-Fi has no backoff
    /// timer (UPLOAD_WAITING_FOR_WIFI), so only a network change starts it.
    var onChanged: (@Sendable () -> Void)?

    init() {}

    func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let next = Self.kind(of: path)
            self.lock.lock()
            let previous = self.kind
            self.kind = next
            self.lock.unlock()
            if next != .none && next != previous { self.onChanged?() }
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }

    func current() -> NetworkKind {
        lock.lock(); defer { lock.unlock() }
        return kind
    }

    static func kind(of path: NWPath) -> NetworkKind {
        guard path.status == .satisfied else { return .none }
        let local = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
        return local && !path.isExpensive && !path.isConstrained ? .unmetered : .metered
    }
}
#endif
