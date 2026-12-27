import Foundation
import SwiftUI
import TrailKit

enum Units {
    private static var isMetric: Bool { Locale.current.measurementSystem == .metric }

    /// A distance walked or along the trail, such as "1.3 mi".
    static func long(_ metres: Double) -> String {
        isMetric
            ? "\((metres / 1000).formatted(.number.precision(.fractionLength(1)))) km"
            : "\((metres / 1609.344).formatted(.number.precision(.fractionLength(1)))) mi"
    }

    static func long(miles: Double) -> String { long(miles * 1609.344) }

    /// A short distance to a trail, such as "120 ft", rounded to what GPS can tell.
    static func short(_ metres: Double) -> String {
        if metres >= 400 { return long(metres) }
        let value = isMetric ? metres : metres * 3.28084
        return "\(Int((value / 10).rounded()) * 10) \(isMetric ? "m" : "ft")"
    }

    static func height(feet: Double) -> String {
        isMetric ? "\(Int((feet / 3.28084 / 5).rounded()) * 5) m" : "\(Int(feet)) ft"
    }

    static func direction(_ degrees: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return names[Int((degrees / 45).rounded()) % 8]
    }

    /// Hours and minutes; "0:07" is seven minutes.
    static func time(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds)) / 60
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    /// The day it was here, such as "Dec 26, 2026".
    static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    /// "2026-12-26" as "Dec 26, 2026".
    static func day(_ iso: String) -> String {
        guard let date = try? Date(iso, strategy: .iso8601.year().month().day()) else { return iso }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

extension Hike {
    /// The length, worded so that a trail system's total never reads as the length of a hike.
    var lengthText: String {
        switch shape {
        case .loop: "\(Units.long(miles: walkMiles ?? trailMiles)) loop"
        case .nearLoop: "\(Units.long(miles: walkMiles ?? trailMiles)), almost a loop"
        case .lollipop: "\(Units.long(miles: walkMiles ?? trailMiles)) round trip"
        case .oneWay: "\(Units.long(miles: walkMiles ?? trailMiles)) one way"
        case .network, .disconnected: "\(Units.long(miles: trailMiles)) of trails"
        }
    }

    var isWarned: Bool { [.closed, .partlyClosed, .rerouted].contains(access.status) }

    /// What the DNR lists, and whether the map can show where.
    var accessExplanation: String {
        let day = access.asOf.map { " on \(Units.day($0))" } ?? ""
        return switch access.status {
        case .closed: "The Michigan DNR listed this trail as closed\(day)."
        case .partlyClosed:
            "The Michigan DNR listed \(Units.long(miles: access.closedMiles)) as closed\(day)."
                + (hasUnplacedClosure ? " The map can’t show which part." : "")
        case .rerouted:
            "The Michigan DNR listed a reroute\(day)." + (hasUnplacedClosure ? " The map can’t show all of it." : "")
        case .noClosureListed: "The Michigan DNR listed no closure\(day). That doesn’t mean it is open."
        case .unknown: "No source reports closures for this trail."
        }
    }
}

extension Hike.Access {
    var title: String {
        switch status {
        case .closed: "Listed as closed"
        case .partlyClosed: "Partly closed"
        case .rerouted: "Rerouted"
        case .noClosureListed: "No closure listed"
        case .unknown: "Closures unknown"
        }
    }
}

extension Hike.Confidence {
    var title: String {
        switch self {
        case .checked: "Checked by a person"
        case .sourcesAgree: "Sources agree"
        case .unverified: "Not confirmed"
        case .needsReview: "Sources disagree"
        }
    }

    var explanation: String {
        switch self {
        case .checked: "A person reviewed this route."
        case .sourcesAgree: "The agency and OpenStreetMap agree on at least 90% of this route."
        case .unverified: "No second source confirms this route."
        case .needsReview: "The route on the map may be wrong or incomplete."
        }
    }

    var color: Color {
        switch self {
        case .checked, .sourcesAgree: .accentColor
        case .unverified: .secondary
        case .needsReview: .orange
        }
    }
}

enum FollowText {
    struct Status {
        var title: String
        var detail: String?
        var icon: String
        var color: Color
    }

    static func status(of tracker: HikeTracker) -> Status {
        var toTrail: String? {
            guard let near = tracker.nearest else { return nil }
            let far = Units.short(near.distance)
            guard let bearing = tracker.bearingToTrail else {
                return "The trail is \(far) away, past a closed part. Use the map to go around it."
            }
            let way = "The trail is \(far) \(Units.direction(bearing))"
            // Only a trail that is all closed is pointed to: it is the way out for someone who is lost.
            if !tracker.hasOpenTrail { return "\(way), but listed as closed" }
            return tracker.isCloserPartClosed ? "\(way). The part closer to you is closed." : way
        }
        var toClosed: String? {
            guard let near = tracker.closedNearby, let bearing = tracker.bearing(to: near) else { return nil }
            return "Closed trail \(Units.short(near.distance)) \(Units.direction(bearing))"
        }
        return switch tracker.status {
        case .waitingForGPS:
            Status(
                title: "Finding you", detail: "This can take a few minutes in airplane mode. Stay in the open.",
                icon: "location.magnifyingglass", color: .secondary)
        case .notReached:
            Status(
                title: "Not on the trail yet", detail: toTrail, icon: "arrow.triangle.turn.up.right.circle",
                color: .blue)
        case .onClosed:
            Status(
                title: "This part is closed", detail: "Turn back, or follow posted signs.", icon: "nosign", color: .red)
        case .onTrail:
            Status(title: "On the trail", detail: toClosed, icon: "checkmark.circle.fill", color: .accentColor)
        case .offTrail:
            Status(title: "Off the trail", detail: toTrail, icon: "exclamationmark.triangle.fill", color: .orange)
        case .gpsLost:
            Status(
                title: "GPS signal lost", detail: "The map shows where you last were.", icon: "location.slash.fill",
                color: .orange)
        }
    }
}
