import CaptureModels
import CoreLocation

/// The street address nearest to a position, for the engineer to read. Display only: the visit and the package keep the
/// recorded coordinates, never this guess. Uses Apple's address lookup, which needs a connection.
enum PlaceLookup {
    enum Result: Equatable {
        case looking
        case found(String)
        case notFound
    }

    static func find(_ g: GPSFix) async -> Result {
        let place = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: g.lat, longitude: g.lon)).first
        guard let place, let text = text(place) else { return .notFound }
        return .found(text)
    }

    /// "12 Main Street, Old Town, Springfield": street (or the place's name), area, city; each once.
    static func text(_ p: CLPlacemark) -> String? {
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
        var parts: [String] = []
        for part in [street.isEmpty ? p.name : street, p.subLocality, p.locality ?? p.administrativeArea] {
            if let part, !part.isEmpty, !parts.contains(part) { parts.append(part) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
