import Foundation
import Network
import Observation

/// UX-S15: whether the iPad has a connection right now, for the offline line in the app header and the upload
/// status ("Waiting to upload: no connection"). Its own NWPathMonitor; the upload scheduler (Platform) keeps its own
/// for starting uploads. NEEDS DEVICE TEST: airplane mode on and off.
@MainActor
@Observable
final class NetworkStatus {
    private(set) var isOnline = true
    @ObservationIgnored private var monitor: NWPathMonitor?

    /// Start watching (once). Previews never call this: they stay "online".
    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.isOnline = online }
        }
        m.start(queue: DispatchQueue(label: "com.prostructengineering.sitecapture.network-status"))
        monitor = m
    }
}
