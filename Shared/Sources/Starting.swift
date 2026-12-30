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

    /// The Action button has picked the hike, so nobody has read what a list says of it.
    static func unseen(_ hike: Hike, _ notice: NoticeText, _ doubts: [Doubt]) -> StartQuestion {
        // What is quiet isn't what is asked about.
        let isQuiet = notice.brief == nil && !notice.asksFirst
        let first = isQuiet ? doubts.first : nil
        let others = doubts.dropFirst(first == nil ? 0 : 1).map { "\($0.title). \($0.text)" }
        return StartQuestion(
            title: first?.title ?? notice.title,
            texts: [hike.name, first?.text ?? notice.text] + others + [
                "Posted signs come first, even off the trail on the map."
            ])
    }

    /// Nobody was there when the hike started.
    static func startedTooFar(_ away: Double?) -> StartQuestion {
        StartQuestion(
            title: "You’re \(away.map(Units.far) ?? "too far") away",
            texts: ["Start the hike when you get there. Nothing is saved of this one."])
    }

    /// The hike was ended on the other device, and the hiker has walked on with this one.
    static func endedThere(_ end: HikePair.LateEnd?) -> StartQuestion {
        let time = end.map { Date(timeIntervalSince1970: $0.at).formatted(date: .omitted, time: .shortened) }
        return StartQuestion(
            title: "Still hiking?",
            texts: [
                "This hike was \(end?.isDropped == true ? "stopped without saving" : "ended") on your \(ThisDevice.other)\(time.map { " at \($0)" } ?? ""), but you have walked on since."
            ])
    }

    /// Most likely started by accident.
    static func hardlyLeft(_ distance: Double) -> StartQuestion {
        StartQuestion(title: "You’ve hardly left", texts: ["\(Units.short(distance)) so far. Too little to save."])
    }
}

/// What nobody knows of the land a hike is on. Its page says it apart from the closures.
struct Doubt {
    let title: String
    let text: String

    static func all(_ hike: Hike) -> [Doubt] { land(LandText(hike)) }

    static func all(_ plan: RoutePlan) -> [Doubt] {
        (OwnWayText(plan).map { [Doubt(title: OwnWayText.title, text: $0.text)] } ?? []) + land(LandText(plan))
    }

    private static func land(_ land: LandText?) -> [Doubt] {
        land.map { [Doubt(title: LandText.title, text: $0.text)] } ?? []
    }
}

extension Hike {
    /// No farther from the trail or its parking than this, m, the hiker is there.
    static let there = 400.0

    static func awayText(_ away: Double) -> String { away <= there ? "You’re here" : "\(Units.far(away)) away" }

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

extension Nearby {
    var isThere: Bool { away.map { $0 <= Hike.there } ?? false }
    /// "You’re here", or how far away. Nil when nobody knows.
    var awayText: String? { away.map(Hike.awayText) }
    /// The place also with the distance: many trails have the same name, such as "Red Trail".
    var whereText: String { [awayText, hike.place].compactMap(\.self).joined(separator: ", ") }
}
