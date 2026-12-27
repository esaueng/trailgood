import Foundation
import SwiftUI
import TrailKit

/// Numbers and dates as DESIGN.md writes them. A number and its unit never end up on two lines.
enum Units {
    private static var isMetric: Bool { Locale.current.measurementSystem == .metric }
    private static let mile = 1609.344

    /// A distance walked or along the trail, such as "1.3 mi".
    static func long(_ metres: Double) -> String {
        let value = metres / (isMetric ? 1000 : mile)
        return "\(value.formatted(.number.precision(.fractionLength(1))))\u{00A0}\(isMetric ? "km" : "mi")"
    }

    static func long(miles: Double) -> String { long(miles * mile) }

    /// How far to drive, such as "4.2 mi" or "17 mi".
    static func far(_ metres: Double) -> String {
        let value = metres / (isMetric ? 1000 : mile)
        return value < 10 ? long(metres) : "\(Int(value.rounded()).formatted())\u{00A0}\(isMetric ? "km" : "mi")"
    }

    /// A short distance to a trail, such as "120 ft", rounded to what GPS can tell.
    static func short(_ metres: Double) -> String {
        if metres >= 400 { return long(metres) }
        let value = isMetric ? metres : metres * 3.28084
        return "\(Int((value / 10).rounded()) * 10)\u{00A0}\(isMetric ? "m" : "ft")"
    }

    static func height(feet: Double) -> String {
        isMetric ? "\(Int((feet / 3.28084 / 5).rounded()) * 5)\u{00A0}m" : "\(Int(feet).formatted())\u{00A0}ft"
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

    /// How long a walk takes: "35 min", or "2½ hours" to the nearest quarter. Brief is "2½ h", for the map.
    static func duration(hours: Double, brief: Bool = false) -> String {
        if hours < 0.875 { return "\(max(5, Int((hours * 12).rounded()) * 5))\u{00A0}min" }
        let quarters = Int((hours * 4).rounded())
        let whole = quarters / 4
        let number = "\(whole > 0 ? "\(whole)" : "")\(["", "¼", "½", "¾"][quarters % 4])"
        return "\(number)\u{00A0}\(brief ? "h" : quarters > 4 ? "hours" : "hour")"
    }

    /// The day it was here, such as "December 26", with the year when it isn't this one.
    static func day(_ date: Date) -> String { day(date, in: .current) }

    /// "2026-12-26" as "December 26".
    static func day(_ iso: String) -> String {
        guard let date = try? Date(iso, strategy: .iso8601.year().month().day()) else { return iso }
        return day(date, in: .gmt)
    }

    private static func day(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        var style = Date.FormatStyle.dateTime.month(.wide).day()
        style.timeZone = zone
        let isThisYear = calendar.component(.year, from: date) == Calendar.current.component(.year, from: .now)
        return date.formatted(isThisYear ? style : style.year())
    }

    static func day(_ day: Hike.Season.Day) -> String {
        // A leap year, so that February 29 is a day.
        let date = Calendar.current.date(from: DateComponents(year: 2028, month: day.month, day: day.day))
        return date?.formatted(.dateTime.month(.wide).day()) ?? "\(day.month)/\(day.day)"
    }
}

extension Hike.Walk {
    /// What the length is, such as "loop".
    var kindText: String {
        switch kind {
        case .loop: "loop"
        case .nearLoop: "almost a loop"
        case .thereAndBack: "there and back"
        case .around: "around"
        }
    }

    var lengthText: String { "\(Units.long(miles: miles)) \(kindText)" }
}

extension Hike {
    /// One line on how long it is. A trail system's total never reads as the length of a hike.
    var summary: String {
        if let walk { return "About \(Units.duration(hours: walk.hours)), \(walk.lengthText)" }
        return totalText
    }

    var totalText: String {
        shape == .oneWay
            ? "\(Units.long(miles: walkMiles ?? trailMiles)) one way"
            : "All trails here, \(Units.long(miles: trailMiles))"
    }

    var isWarned: Bool { [.closed, .partlyClosed, .rerouted].contains(access.status) }

    var surfaceText: String {
        switch surface {
        case nil, "None"?: "Not known"
        case "Dirt Natural"?: "Dirt path"
        case "Asphalt"?, "Concrete"?: "Paved"
        case "Crushed Limestone"?: "Crushed stone"
        case "Grass Turf"?: "Grass"
        case let other?: other
        }
    }

    var confidenceText: String {
        switch confidence {
        case .checked: "A person has checked it"
        case .sourcesAgree: "Two maps agree on at least 90% of it"
        case .unverified: "No second map confirms it"
        case .needsReview: "The maps we checked don’t agree here"
        }
    }

    /// The agency's own notes, without one that is only a part of another.
    var notes: [String] {
        access.notes.enumerated().filter { i, note in
            !access.notes.enumerated().contains { j, other in
                i != j && other.contains(note) && (other != note || j < i)
            }
        }.map(\.element)
    }
}

/// What the data says about closures, never stronger than it does. See the closures table in DESIGN.md.
struct NoticeText {
    enum Tone { case stop, care, quiet }

    let title: String
    /// In a list. Nil when there is nothing to warn of.
    let brief: String?
    let text: String
    let tone: Tone
    /// In place of the `closed` sign.
    let mark: String?

    init(_ hike: Hike, on date: Date = .now) {
        let read = hike.access.asOf.map { "Read from the Michigan DNR on \(Units.day($0))." }
        let seasons = hike.seasons.map { "\(Units.day($0.from)) to \(Units.day($0.to))" }.formatted(.list(type: .and))
        let season = hike.isOutOfSeason(on: date) ? "The listed season is \(seasons)." : nil
        let reasons = hike.access.reasons.map(Self.sentence)
        let unplaced = hike.hasUnplacedClosure ? "We can’t show where on the map." : nil
        let unknown = "None of our sources reports closures for this trail."
        func all(_ parts: [String?]) -> String { parts.compactMap(\.self).joined(separator: " ") }

        switch hike.notice(on: date) {
        case .closed:
            (title, brief, tone, mark) = ("Closed", "Closed", .stop, nil)
            text = all(reasons + [read, season])
        case .partlyClosed:
            title = "Partly closed: \(Units.long(miles: hike.access.closedMiles))"
            (brief, tone, mark) = ("Partly closed", .stop, nil)
            let shown =
                hike.lines(.reroute).isEmpty
                ? "The map shows where." : "The map shows where, and the signed way around it."
            text = all(reasons + [unplaced ?? shown, "Follow the signs there.", read, season])
        case .rerouted:
            (title, brief, tone, mark) = ("Rerouted", "Rerouted", .care, "!")
            text = all(reasons + ["Follow the signs there.", unplaced, read, season])
        case .outOfSeason:
            (title, brief, tone, mark) = ("Out of season", "Out of season", .care, "!")
            text = all([season] + (hike.access.status == .unknown ? [unknown] : ["No closure is listed.", read]))
        case .closuresUnknown:
            (title, brief, tone, mark) = ("Closures unknown", "Closures unknown", .care, "?")
            text = "\(unknown) Look at the sign at the start."
        case .noClosureListed:
            (title, brief, tone, mark) = ("No closure listed", nil, .quiet, nil)
            text = all([read, "That doesn’t mean it is open: posted signs come first."])
        }
    }

    /// "Closed Due To Timber Harvest" as "Closed due to timber harvest."
    private static func sentence(_ reason: String) -> String {
        let words = reason.split(separator: " ")
        let isTitle = words.allSatisfy { $0.first?.isUppercase == true && $0.dropFirst().allSatisfy(\.isLowercase) }
        let text = isTitle ? reason.prefix(1) + reason.dropFirst().lowercased() : reason[...]
        return text.last?.isPunctuation == true ? String(text) : "\(text)."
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
                return "The trail is \(far) away, past a closed part. Stay off that part."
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
                color: .lake)
        case .onClosed:
            Status(
                title: "This part is closed", detail: "Leave it, and follow posted signs.", icon: "nosign", color: .stop
            )
        case .onTrail:
            Status(title: "On the trail", detail: toClosed, icon: "checkmark.circle.fill", color: Color(uiColor: .go))
        case .offTrail:
            Status(title: "Off the trail", detail: toTrail, icon: "exclamationmark.triangle.fill", color: .care)
        case .gpsLost:
            Status(
                title: "GPS signal lost", detail: "The map shows where you last were.", icon: "location.slash.fill",
                color: .care)
        }
    }
}
