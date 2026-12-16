import CaptureModels
import CoreLocation
import Foundation
import UIKit
import VisitFlow

/// Downloads a project file over HTTPS (short-lived signed URL from our server). NEEDS DEVICE TEST.
struct URLSessionFileFetcher: FileFetching {
    /// Ephemeral: client drawings are not kept in a URL cache outside the protected project folder.
    private static let session = URLSession(configuration: .ephemeral)
    /// Web URLs only (wrapped in `PolicyCheckedFetcher`); the demo server's drawings use `LocalFileFetcher`.
    func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await Self.session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ServerError(code: .hubFileUnavailable)
        }
        return data
    }
}

/// One GPS fix for the Arrive step (CoreLocation, when-in-use permission). NEEDS DEVICE TEST.
final class CoreLocationProvider: NSObject, LocationProviding, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<GPSFix?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    @MainActor
    func currentFix() async -> GPSFix? {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        guard manager.authorizationStatus != .denied, manager.authorizationStatus != .restricted else { return nil }
        return await withCheckedContinuation { c in
            continuation?.resume(returning: nil)
            continuation = c
            manager.requestLocation()
            // Give up after 20 s: the engineer gives a reason instead.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.finish(nil) }
        }
    }

    private func finish(_ fix: GPSFix?) {
        continuation?.resume(returning: fix)
        continuation = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let fix = GPSFix(lat: l.coordinate.latitude, lon: l.coordinate.longitude, accuracyM: l.horizontalAccuracy)
        DispatchQueue.main.async { self.finish(fix) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async { self.finish(nil) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {}
}

enum DeviceInfo {
    /// Model identifier (e.g. "iPad14,5"), OS version and app version for the manifest.
    static func current() -> Manifest.Device {
        var info = utsname()
        uname(&info)
        let model = withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return Manifest.Device(model: model, osVersion: UIDevice.current.systemVersion,
                               appVersion: AppDependencies.appVersion, appBuild: AppDependencies.appBuild)
    }
}
