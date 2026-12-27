import CoreLocation
import MapKit
import TrailKit

/// Something to know before a hike starts.
struct StartQuestion {
    let title: String
    let texts: [String]

    /// Nothing is recorded from home.
    static func tooFar(_ away: Double?) -> StartQuestion {
        StartQuestion(
            title: "You’re \(away.map(Units.far) ?? "too far") away", texts: ["Start the hike when you get there."])
    }

    /// Something is closed or rerouted.
    static func warned(_ notice: NoticeText) -> StartQuestion {
        StartQuestion(
            title: notice.title, texts: [notice.text, "Posted signs come first, even off the trail on the map."])
    }

    /// Nobody was there when the hike started.
    static func startedTooFar(_ away: Double?) -> StartQuestion {
        StartQuestion(
            title: "You’re \(away.map(Units.far) ?? "too far") away",
            texts: ["Start the hike when you get there. Nothing is saved of this one."])
    }

    /// Most likely started by accident.
    static func hardlyLeft(_ distance: Double) -> StartQuestion {
        StartQuestion(title: "You’ve hardly left", texts: ["\(Units.short(distance)) so far. Too little to save."])
    }
}

extension Hike {
    /// No farther from the trail or its parking than this, m, the hiker is there.
    static let there = 400.0

    var toWhere: String { "Directions to the \(parking.isEmpty ? "start" : "parking")" }

    /// Opens Apple Maps, which needs a connection. TrailGood itself never uses one.
    @MainActor func drive(from place: Coordinate?) {
        let parking = parking(from: place)
        guard let end = parking?.coordinate ?? start else { return }
        let item = MKMapItem(location: CLLocation(latitude: end.latitude, longitude: end.longitude), address: nil)
        item.name = parking?.name ?? (parking == nil ? name : "Parking for \(name)")
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

struct Nearby: Identifiable {
    let hike: Hike
    /// In a straight line, m.
    let away: Double?

    var id: Hike.ID { hike.id }
    var isThere: Bool { away.map { $0 <= Hike.there } ?? false }
    /// "You’re here", or how far away. Nil when nobody knows.
    var awayText: String? { away.map { isThere ? "You’re here" : "\(Units.far($0)) away" } }
}

extension [Hike] {
    /// The nearest first, or by name when the app doesn't know where the hiker is.
    func sorted(from place: Coordinate?) -> [Nearby] {
        guard let place else {
            return sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map {
                Nearby(hike: $0, away: nil)
            }
        }
        return map { Nearby(hike: $0, away: $0.distance(from: place)) }.sorted { ($0.away ?? 0) < ($1.away ?? 0) }
    }
}
