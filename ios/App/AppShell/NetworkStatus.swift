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
    /// Online on Wi-Fi or a cable, not mobile data or Low Data Mode (C-02b: background project downloads).
    private(set) var isUnmetered = true
    /// Called on the main actor whenever the connection changes (the app starts a project check on Wi-Fi).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var monitor: NWPathMonitor?

    /// Start watching (once). Previews never call this: they stay "online".
    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let unmetered = online && !path.isExpensive && !path.isConstrained
            Task { @MainActor in
                guard let self else { return }
                let changed = self.isOnline != online || self.isUnmetered != unmetered
                self.isOnline = online
                self.isUnmetered = unmetered
                if changed { self.onChange?() }
            }
        }
        m.start(queue: DispatchQueue(label: "com.prostructengineering.sitecapture.network-status"))
        monitor = m
    }
}
