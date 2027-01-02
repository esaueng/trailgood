import Foundation
import SwiftUI
import TrailKit

/// Numbers and dates as DESIGN.md writes them, in the units the hiker has chosen. A number and its unit never end up on two
/// lines.
enum Units {
    static var isMetric: Bool { chosen.length == .kilometers }
    static let mile = 1609.344
    /// A mile or a kilometer, m.
    static var longUnit: Double { isMetric ? 1000 : mile }

    /// A distance walked or along the trail, such as "1.3 mi".
    static func long(_ metres: Double) -> String {
        let value = metres / longUnit
        return "\(value.formatted(.number.precision(.fractionLength(1))))\u{00A0}\(isMetric ? "km" : "mi")"
    }

    static func long(miles: Double) -> String { long(miles * mile) }

    /// How far to drive, such as "4.2 mi" or "17 mi".
    static func far(_ metres: Double) -> String {
        let value = metres / longUnit
        return value < 10 ? long(metres) : "\(Int(value.rounded()).formatted())\u{00A0}\(isMetric ? "km" : "mi")"
    }

    /// A short distance to a trail, such as "120 ft", rounded to what GPS can tell.
    static func short(_ metres: Double) -> String {
        if metres >= 400 { return long(metres) }
        let value = isMetric ? metres : metres * 3.28084
        return "\(max(1, Int((value / 10).rounded())) * 10)\u{00A0}\(isMetric ? "m" : "ft")"
    }

    /// "1.2 of 3.6 mi", of a way with this much still left. It fits what is shown as left.
    static func share(left: Double, of total: Double) -> String {
        func tenths(_ metres: Double) -> Double { (metres / longUnit * 10).rounded() / 10 }
        let done = max(0, tenths(total) - tenths(left))
        return "\(done.formatted(.number.precision(.fractionLength(1)))) of \(long(total))"
    }

    /// The time of day, such as "2:35 PM".
    static func clock(_ time: Double) -> String {
        Date(timeIntervalSince1970: time).formatted(date: .omitted, time: .shortened)
    }

    /// The same without "AM" or "PM", as the clock of a watch has it. watchOS 26 writes "05:01" when asked for that itself.
    static func clockFace(_ time: Double) -> String {
        [Calendar.current.amSymbol, Calendar.current.pmSymbol]
            .reduce(clock(time)) { $0.replacing($1, with: "") }
            .trimmingCharacters(in: .whitespaces)
    }

    /// A full hour, such as "3 PM", and anything else as `clock` has it.
    static func hour(_ time: Date) -> String {
        let hasMinutes = Calendar.current.component(.minute, from: time) != 0
        let hour = time.formatted(.dateTime.hour())
        // Where the clock has 24 hours, "15" alone would be no time.
        return hasMinutes || hour.allSatisfy(\.isNumber) ? clock(time.timeIntervalSince1970) : hour
    }

    /// A full hour of these days: "10 AM", "10 PM yesterday", "10 AM tomorrow" or "December 24, 10 AM".
    static func hour(_ time: Date, seenAt now: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: time)
        ).day
        return switch days {
        case 0: hour(time)
        case -1: "\(hour(time)) yesterday"
        case 1: "\(hour(time)) tomorrow"
        default: "\(time.formatted(.dateTime.month(.wide).day())), \(hour(time))"
        }
    }

    /// What a map takes, such as "46 MB".
    static func size(_ bytes: Int) -> String {
        let megabytes = Double(bytes) / 1_000_000
        return megabytes < 999.5
            ? "\(max(1, Int(megabytes.rounded())))\u{00A0}MB"
            : "\((megabytes / 1000).formatted(.number.precision(.fractionLength(1))))\u{00A0}GB"
    }

    static func height(feet: Double) -> String { height(feet * 0.3048) }

    /// How high a place is or how much a way climbs, such as "310 ft": to 10 ft or 5 m, as no height is surer than that.
    static func height(_ metres: Double) -> String {
        isMetric
            ? "\((Int((metres / 5).rounded()) * 5).formatted())\u{00A0}m"
            : "\((Int((metres / 0.3048 / 10).rounded()) * 10).formatted())\u{00A0}ft"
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

    /// How long somebody was walking, to the minute: "20 min" or "1 h 2 min".
    static func span(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let rest = minutes < 60 || minutes % 60 > 0 ? "\(minutes % 60)\u{00A0}min" : nil
        return [minutes < 60 ? nil : "\(minutes / 60)\u{00A0}h", rest].compactMap(\.self).joined(separator: " ")
    }

    /// Between two times, s: "35 to 45 min", or "45 min to 1¼ hours". Rounded away from each other, so that it doesn't promise
    /// more than is known.
    static func duration(from least: Double, to most: Double) -> String {
        // Reckoning with halves of a second must not make it a step more.
        let from = duration(hours: (least + 1) / 3600, rounded: .down)
        let to = duration(hours: (most - 1) / 3600, rounded: .up)
        if from == to { return to }
        let (a, b) = (from.split(separator: "\u{00A0}"), to.split(separator: "\u{00A0}"))
        let isSameUnit = a.last == b.last || a.last == "hour" && b.last == "hours"
        return "\(isSameUnit ? String(a[0]) : from) to \(to)"
    }

    /// How long a walk takes: "35 min", or "2½ hours" to the nearest quarter. Brief is "2½ h", for the map.
    static func duration(
        hours: Double, brief: Bool = false, rounded rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero
    ) -> String {
        // 53 minutes are no hour yet for whoever says "at least".
        if hours < (rule == .down ? 1 : 0.875) { return "\(max(5, Int((hours * 12).rounded(rule)) * 5))\u{00A0}min" }
        let quarters = Int((hours * 4).rounded(rule))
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

    /// The first line of a row: "About 1¾ hours · 3.6 mi", or "11.6 mi of trails" where the data marks no walk.
    func lengthLine(for pace: PersonalPace) -> String {
        if let walk {
            let length = Units.long(miles: walk.miles)
            return pace.forecast(for: walk).map { "About \(Units.duration(hours: $0.time / 3600)) · \(length)" }
                ?? length
        }
        return totalLine
    }

    /// The same where the data marks no walk.
    var totalLine: String {
        shape == .oneWay
            ? "\(Units.long(miles: walkMiles ?? trailMiles)) one way" : "\(Units.long(miles: trailMiles)) of trails"
    }

    /// The second one: "There and back, 700 ft up". Nil without a walk.
    var kindLine: String? {
        walk.map { walk in
            let kind = walk.kind == .around ? "around the outside" : walk.kindText
            let climb = walk.climbFeet.map { $0 < 30 ? "hardly any climb" : "\(Units.height(feet: $0)) up" }
            return [kind.prefix(1).uppercased() + kind.dropFirst(), climb].compactMap(\.self).joined(separator: ", ")
        }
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
}

extension Hike {
    /// Said on the trail for as long as the hike goes on, on every device. Nil while the closures are recent, and where no
    /// source reports any.
    func oldClosures(on date: Date = .now) -> String? {
        guard case .old(let read) = access.age(at: date) else { return nil }
        return "Closures are old, last read on \(Units.day(read))."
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
    /// It is worth a question before a hike starts.
    var asksFirst = false

    init(_ hike: Hike, on date: Date = .now) {
        let read = Self.read([hike]).map { "Read \($0)." }
        let seasons = hike.seasons.map { "\(Units.day($0.from)) to \(Units.day($0.to))" }.formatted(.list(type: .and))
        let season = hike.isOutOfSeason(on: date) ? "The listed season is \(seasons)." : nil
        let reasons = hike.access.reasons.map(Self.sentence)
        let unplaced = hike.hasUnplacedClosure ? "We can’t show where on the map." : nil
        // A note alone doesn't say whether this trail is closed.
        let others = Hike.Access.Agency.allCases.filter { !hike.access.notes(of: $0).isEmpty }
        let unknown =
            others.isEmpty
            ? "None of our sources reports closures for this trail."
            : "None of our sources says whether this trail is closed, but \(Self.names(others)) \(others.count == 1 ? "has" : "have") a note on closures here."
        let isOld = hike.access.age(at: date).isOld
        // What is listed is still said, but it may not be all.
        let old = isOld ? Self.old : nil
        func all(_ parts: [String?]) -> String { parts.compactMap(\.self).joined(separator: " ") }

        asksFirst = hike.isWarned || isOld
        switch hike.notice(on: date) {
        case .closed:
            (title, brief, tone, mark) = ("Closed", "Closed", .stop, nil)
            text = all(reasons + [read, old, season])
        case .partlyClosed:
            let length = hike.access.closedMiles
            // Without a length nobody knows how much of it.
            title = length < 0.05 ? "Partly closed" : "Partly closed: \(Units.long(miles: length))"
            (brief, tone, mark) = ("Partly closed", .stop, nil)
            let shown =
                hike.lines(.reroute).isEmpty
                ? "The map shows where." : "The map shows where, and the signed way around it."
            text = all(reasons + [unplaced ?? shown, "Follow the signs there.", read, old, season])
        case .rerouted:
            (title, brief, tone, mark) = ("Rerouted", "Rerouted", .care, "!")
            text = all(reasons + ["Follow the signs there.", unplaced, read, old, season])
        case .outOfSeason:
            (title, brief, tone, mark) = ("Out of season", "Out of season", .care, "!")
            text = all([season, hike.access.status == .unknown ? unknown : "No closure is listed.", read, old])
        case .closuresUnknown:
            (title, brief, tone, mark) = ("Closures unknown", "Closures unknown", .care, "?")
            text = all([unknown, "Look at the sign at the start.", read, old])
        case .noClosureListed where isOld:
            (title, brief, tone, mark) = ("Closures are old", nil, .care, "!")
            let day = Self.read([hike]).map { "Last read \($0). " } ?? ""
            text =
                "\(day)None was listed then, but something may have closed since. \(Self.getNew)"
        case .noClosureListed:
            (title, brief, tone, mark) = ("No closure listed", nil, .quiet, nil)
            text = all([read, "That doesn’t mean it is open: posted signs come first."])
        }
    }

    /// What matters most about a route: what is wrong on it, and else what is known of the trails it uses.
    init(_ plan: RoutePlan, on date: Date = .now) {
        let reasons = plan.reasons.map(Self.sentence)
        let lastRead = plan.along.compactMap(\.access.asOf).min()
        let read = Self.read(plan.along).map {
            let isOld = lastRead.map { ClosureAge(read: $0, now: date).isOld } ?? false
            return isOld ? "Read \($0). \(Self.old)" : "Read \($0)."
        }
        func all(_ parts: [String?]) -> String { parts.compactMap(\.self).joined(separator: " ") }
        let closed = plan.along.filter { $0.access.status == .partlyClosed }

        if !plan.unplaced.isEmpty {
            (title, brief, tone, mark) = ("Partly closed", "Partly closed", .stop, nil)
            let hikes = plan.unplaced.formatted(.list(type: .and))
            text = all([
                "A part of \(hikes) is closed or rerouted, and we can’t show where on the map. So we lead nobody along this route.",
                read,
            ])
        } else if !plan.closed.isEmpty {
            (title, brief, tone, mark) = ("Closed part on this route", "Closed part", .stop, nil)
            let now =
                plan.own.isEmpty
                ? "\(Self.change) to go around it." : "We lead nobody along it, so you can’t follow this route now."
            text = all(reasons + ["The map shows where.", now, read])
        } else if plan.isUnread {
            (title, brief, tone, mark) = ("Can’t check this route", "Can’t check this route", .care, "!")
            text =
                "The trails around it can’t be read right now, so we don’t know what is closed there and can’t lead you along it. \(Self.readAgain)"
        } else if !plan.isReady {
            (title, brief, tone, mark) = ("Not all on our trails", "Not all on our trails", .care, "!")
            text =
                plan.known.isEmpty
                ? "None of this route is on a trail we know, so we can’t lead you along it."
                : "\(Units.short(max(plan.unknownLength, 3))) of it isn’t on a trail we know, or the trails don’t join there. The map shows where, in gray dots. We can’t lead you along that."
        } else if let hike = closed.first {
            let isNear = !plan.hike.lines(.closed).isEmpty
            title = isNear ? "Closed part nearby" : "Closed part elsewhere"
            (brief, tone, mark, asksFirst) = (title, .stop, nil, true)
            text = all(
                ["A part of \(hike.name) is closed, but not on this route."] + hike.access.reasons.map(Self.sentence)
                    + ["Follow the signs there.", read])
        } else {
            // The most severe of the trails it uses, and of those alike the one read longest ago. Of the hiker's own way
            // nobody reports closures.
            let order = Hike.Notice.allCases
            let own = plan.own.isEmpty ? [] : [Hike.withoutTrail(named: "")]
            let worst = (own + plan.along).min {
                let (a, b) = (order.firstIndex(of: $0.notice(on: date)), order.firstIndex(of: $1.notice(on: date)))
                return (a ?? 0, $0.access.asOf ?? .distantPast) < (b ?? 0, $1.access.asOf ?? .distantPast)
            }
            let isOwn = worst?.hasNoTrail == true
            let notice = isOwn ? NoticeText(ownWay: plan) : NoticeText(worst ?? plan.hike, on: date)
            (title, brief, tone, mark) = (notice.title, notice.brief, notice.tone, notice.mark)
            let isOne = plan.along.count < 2 || isOwn || notice.tone == .quiet || notice.brief == nil
            // The worst can be one that no source reports closures for. Then those of the others can still be old.
            let others = lastRead.flatMap { read in
                worst?.access.asOf == nil && ClosureAge(read: read, now: date).isOld
                    ? "The closures of the others were last read on \(Units.day(read)). \(Self.old)" : nil
            }
            asksFirst = notice.asksFirst || others != nil
            text = all([isOne ? notice.text : "\(worst?.name ?? ""): \(notice.text)", others])
        }
    }

    private init(ownWay plan: RoutePlan) {
        (title, brief, tone, mark) = ("Closures unknown", "Closures unknown", .care, "?")
        let isWhere = plan.along.isEmpty ? "where this route goes" : "where this route is on no trail we know"
        text = "None of our sources reports closures \(isWhere). Posted signs come first."
    }

    private static let old = "That is long ago, so more may have closed since."

    /// "from the Michigan DNR on December 26", with the day of what was read longest ago. Nil when nobody was asked.
    private static func read(_ hikes: [Hike]) -> String? {
        guard let day = hikes.compactMap(\.access.asOf).min() else { return nil }
        let agencies = Set(hikes.flatMap(\.access.readFrom))
        return "from \(names(Hike.Access.Agency.allCases.filter(agencies.contains))) on \(Units.day(day))"
    }

    private static func names(_ agencies: [Hike.Access.Agency]) -> String {
        agencies.map { "the \($0.rawValue)" }.formatted(.list(type: .and))
    }

    /// What to do about old closures. The watch app can't connect to anything.
    #if os(watchOS)
        static let getNew = "Open TrailGood on your iPhone to get new ones."
        private static let readAgain = "Open TrailGood on your iPhone to get them again."
        /// The watch only shows routes.
        private static let change = "Change the route on your iPhone"
    #else
        static let getNew = "Connect to the internet to get new ones."
        private static let readAgain = "Open TrailGood again when you have a signal."
        private static let change = "Change the route"
    #endif

    /// "Closed Due To Timber Harvest" as "Closed due to timber harvest."
    static func sentence(_ reason: String) -> String {
        let words = reason.split(separator: " ")
        let isTitle = words.allSatisfy { $0.first?.isUppercase == true && $0.dropFirst().allSatisfy(\.isLowercase) }
        let text = isTitle ? reason.prefix(1) + reason.dropFirst().lowercased() : reason[...]
        return text.last?.isPunctuation == true ? String(text) : "\(text)."
    }
}

/// That the land may be private. Nil when the data doesn't say so, and then nothing is said about the land: that isn't the
/// same as public.
struct LandText {
    static let title = "May be private"

    let text: String

    init?(_ hike: Hike) {
        guard let why = hike.mayBePrivate else { return nil }
        text = Self.text([NoticeText.sentence(why)], "its line")
    }

    /// Of a route, only of the trails that it follows over such land. The same doubt about several is said once.
    init?(_ plan: RoutePlan) {
        guard !plan.mayBePrivate.isEmpty else { return nil }
        var said: [(why: String, names: [String])] = []
        for hike in plan.mayBePrivate {
            guard let why = hike.mayBePrivate else { continue }
            if let i = said.firstIndex(where: { $0.why == why }) {
                said[i].names.append(hike.name)
            } else {
                said.append((why, [hike.name]))
            }
        }
        let isOne = plan.along.count < 2
        text = Self.text(
            said.map { why, names in
                (isOne ? "" : "\(names.formatted(.list(type: .and))): ") + NoticeText.sentence(why)
            }, "that part of the line")
    }

    private static func text(_ why: [String], _ line: String) -> String {
        "\(why.joined(separator: " ")) Follow the signs there. On the map \(line) has dots."
    }
}

/// That a route goes where its hiker once walked, on no trail we know. Nil when it doesn't.
struct OwnWayText {
    static let title = "Your own way"

    let text: String

    init?(_ plan: RoutePlan) {
        guard !plan.own.isEmpty else { return nil }
        text =
            plan.known.isEmpty
            ? "This route isn’t on a trail we know, so it follows the way you walked. We don’t know whose land that is, or if it’s closed. On the map its line has dots."
            : "\(Units.short(plan.ownLength)) of it isn’t on a trail we know, so there it follows the way you walked. We don’t know whose land that is, or if it’s closed. On the map that part of the line has dots."
    }
}

/// The next turn of a walk, in the words of DESIGN.md.
struct TurnWords: Equatable {
    /// "Turn left", for when it is here.
    let word: String
    /// How far the arrow turns, degrees. It shows how the walk goes on for who comes along it, whichever way they face. Nil where
    /// an arrow could be taken for another trail.
    let arrow: Double?
    /// "240 ft".
    let distance: String
    /// "Left in 240 ft", or "Turn left" when it is here.
    let title: String
    /// What else there is to say about it.
    let line: String?
    /// The same on the wrist, under the distance: "turn left", or "left onto Shore Trail".
    let brief: String
    /// What of it is worth saying aloud again: that it comes, that it is near and that it is here, and not every few steps.
    let news: String

    init(_ turn: NextTurn) {
        distance = Units.short(turn.distance)
        let onto = turn.onto.map { "onto \($0)" }
        let ahead: String
        switch turn.way {
        case .left: (word, ahead, arrow) = ("Turn left", "Left", -90)
        case .right: (word, ahead, arrow) = ("Turn right", "Right", 90)
        case .keepLeft: (word, ahead, arrow) = ("Keep left", "Keep left", -45)
        case .keepRight: (word, ahead, arrow) = ("Keep right", "Keep right", 45)
        case .straight: (word, ahead, arrow) = ("Go straight on", "Straight on", 0)
        case .around: (word, ahead, arrow) = ("Turn around", "Turn around", 180)
        case .look:
            (word, title, arrow, brief) = ("Look at the map", "Look at the map", nil, "look at the map")
            line = "\(turn.isHere ? "" : "In \(distance). ")Follow the green line."
            news = "\(turn.place) \(turn.isHere)"
            return
        }
        title = turn.isHere ? word : "\(ahead) in \(distance)"
        line = onto.map { "\($0.prefix(1).uppercased())\($0.dropFirst())." }
        brief = onto.map { "\(ahead.lowercased()) \($0)" } ?? word.lowercased()
        news = "\(turn.way) \(turn.place) \(turn.isHere ? "here" : turn.isNear ? "near" : "far")"
    }
}

/// What the band says during a hike, in the words of DESIGN.md's table.
struct BandText: Equatable {
    /// Green: you are right. Amber: look. Red: closed. Ink: the app isn't guiding you now.
    enum Tone { case green, amber, red, ink }

    let tone: Tone
    /// Nil when only words can say it, such as a direction while nobody knows which way the hiker is facing.
    var sign: Sign?
    /// How far the arrow turns, degrees. Up is straight on.
    var turn = 0.0
    let title: String
    let line: String?
    /// VoiceOver says it again when this is another one. Nil where the title is what tells.
    private(set) var news: String?

    /// - Parameter estimate: How long it still takes, when that is known.
    init(_ guidance: Guidance, _ estimate: Estimate?) {
        let nearby = Self.nearby(guidance)
        if let caution = guidance.caution, Self.isCalm(guidance) {
            (tone, title) = (.amber, caution.title)
            // What to do next is never left out.
            let turn = guidance.turn.flatMap { $0.isNear ? "\(TurnWords($0).title)." : nil }
            line = [caution.line, turn].compactMap(\.self).joined(separator: " ")
            return
        }
        let later = Self.later(guidance)
        let noWayBack =
            guidance.hasClosedPart
            ? "We know no way back that avoids the closed part." : "We know no way back along the trail."
        func all(_ parts: String?...) -> String? {
            let parts = (parts + [nearby, later]).compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        switch guidance.now {
        case .paused:
            (tone, sign, title) = (.ink, .paused, "Paused")
            line = "No distance, time or warnings until you go on."
        case .finding:
            (tone, sign, title) = (.ink, .gps, "Finding you")
            line =
                guidance.hasPlace
                ? "Stay in the open. The map shows where you last were."
                : "This can take a few minutes. Stay in the open."
        case .gpsLost:
            (tone, sign, title) = (.ink, .gpsLost, "GPS signal lost")
            line = "The map shows where you last were."
        case .driving:
            (tone, title) = (.ink, "Still hiking?")
            line = all("You seem to be driving, so nothing is counted.")
        case .onClosed:
            (tone, sign, title) = (.red, .closed, "This part is closed")
            line = "Leave it, and follow posted signs. \(noWayBack)"
        case .closedAhead(let distance, let turnsAround):
            (tone, sign, title) = (.red, .closed, "Closed part ahead")
            line = "It starts in \(Units.short(distance)). \(turnsAround ? "Turn around." : "Don’t go past it.")"
        case .back:
            (tone, sign, title) = (.green, .tick, "You’re back")
            line = all(guidance.isParkingAtStart ? "This is the parking." : "This is where you started.")
        case .offTrail(let toTrail):
            (tone, title) = (.amber, guidance.isOwnWay ? "Off your route" : "Off the trail")
            let to = Self.toTrail(toTrail, guidance)
            (sign, turn) = (to.sign, to.turn)
            line = all(to.text)
        case .notReached(let toTrail):
            (tone, title) = (.ink, guidance.isOwnWay ? "Not on your route yet" : "Not on the trail yet")
            let to = Self.toTrail(toTrail, guidance)
            (sign, turn) = (to.sign, to.turn)
            line = all(to.text)
        case .wayBack(let bearing, let way):
            tone = guidance.isAllClosed ? .red : .green
            if let way {
                (sign, turn) = (.arrow, Self.eighth(way))
                title =
                    switch abs(turn) {
                    case ...45: "Keep going"
                    case 135...: "Turn around"
                    default: turn < 0 ? "Go left" : "Go right"
                    }
            } else {
                title = "Go \(Units.direction(bearing))"
            }
            line = all(
                Self.toStart(guidance), Self.time(estimate, guidance),
                guidance.isAllClosed ? "The trail is listed as closed." : nil)
        case .wayBackOnMap:
            (tone, title) = (.green, "Look at the map")
            line = all("Follow the yellow line.", Self.toStart(guidance), Self.time(estimate, guidance))
        case .allClosed:
            (tone, sign, title) = (.red, .closed, "This trail is closed")
            line = all(Self.back(guidance), "Follow posted signs.")
        case .onTrail:
            (tone, sign, title) = (.green, .tick, guidance.isOwnWay ? "On your route" : "On the trail")
            line = all(
                guidance.isAtStart ? "You’re at the start." : Self.back(guidance) ?? noWayBack,
                Self.time(estimate, guidance))
        case .onOwnWay(let toStart):
            if guidance.closedNearby != nil {
                (tone, sign, title) = (.amber, .closed, "Closed part nearby")
                line = all("Stay off it, and follow posted signs.")
            } else {
                (tone, title) = (.ink, "Hiking")
                line = all(
                    guidance.isAtStart ? "You’re at the start." : Self.back(guidance),
                    toStart.map { "We can’t lead you back the way you came. \(Self.start($0))" },
                    Self.time(estimate, guidance))
            }
        case .offRoute(let distance, let toward):
            (tone, title) = (.amber, "Off your route")
            (sign, turn) = (toward?.turn.map { _ in .arrow }, toward?.turn.map(Self.eighth) ?? 0)
            line = all(
                distance.map { "You left it \(Units.short($0)) from here\(toward.map { ", \(Self.side($0))" } ?? "")." }
                    ?? "The map shows it.")
        case .routeEnd:
            (tone, sign) = (.green, .tick)
            title = guidance.isOwnRoute ? "End of your route" : "End of the walk"
            line = all(Self.back(guidance), Self.time(estimate, guidance))
        case .onRoute(let place):
            tone = .green
            let turn = guidance.turn.map(TurnWords.init)
            if let turn {
                (sign, self.turn, title, news) = (
                    turn.arrow.map { _ in .arrow }, turn.arrow ?? 0, turn.title, turn.news
                )
            } else {
                (sign, title) = (.tick, guidance.isOwnRoute ? "On your route" : "On the trail")
            }
            line = all(
                turn?.line,
                guidance.isAtStart
                    ? "You’re at the start." : "\(Units.share(left: place.left, of: place.total)) along it.",
                guidance.wayBack == nil ? noWayBack : nil
            )
        }
    }

    /// The hiker is on the trail and nothing is wrong there, so the band can say what comes later. Never on a closed one.
    static func isCalm(_ guidance: Guidance) -> Bool {
        switch guidance.now {
        case .onTrail, .onRoute, .onOwnWay, .wayBack, .wayBackOnMap:
            !guidance.isAllClosed && !guidance.isNearClosed && guidance.closedNearby == nil
        default: false
        }
    }

    /// What comes later, in short, under something that is more important now. A closed part has the band for itself.
    static func later(_ guidance: Guidance) -> String? {
        switch guidance.now {
        case .offTrail, .offRoute: guidance.closedNearby == nil ? guidance.caution.map { "\($0.title)." } : nil
        default: nil
        }
    }

    /// "Try a warning": as a real one, and it says that it isn't.
    static var tried: BandText { BandText(tried: "The trail would be \(Units.short(61)) to your left.") }

    private init(tried line: String) {
        (tone, sign, turn, title) = (.amber, .arrow, -90, "Off the trail")
        self.line = "This is only a try. \(line)"
    }

    /// While the app can't know where the hiker is.
    init(_ issue: HikeSession.Issue) {
        (tone, sign) = (.ink, .gpsLost)
        switch issue {
        case .off: (title, line) = ("Location is off", "Turn on Location Services in Settings.")
        case .denied: (title, line) = ("No location", "Allow TrailGood to use your location in Settings.")
        case .approximate: (title, line) = ("Precise Location is off", "Turn it on in Settings to follow the trail.")
        }
    }

    static func nearby(_ guidance: Guidance) -> String? {
        guidance.closedNearby.map { "Closed part \(way($0))." }
    }

    /// "The start is 1.2 mi northeast, in a straight line."
    static func start(_ toward: Guidance.Toward) -> String { "The start is \(way(toward)), in a straight line." }

    /// "1.1 mi to the start."
    private static func toStart(_ guidance: Guidance) -> String {
        let to = guidance.isParkingAtStart ? "the parking" : "the start"
        return "\(Units.short(guidance.wayBack?.length ?? 0)) to \(to)."
    }

    /// "About 35 min, there at about 2:35 PM.", and "on level ground" when nobody knows what the way back climbs.
    private static func time(_ estimate: Estimate?, _ guidance: Guidance) -> String? {
        let ground = guidance.forecast?.isClimbKnown == true ? "" : " on level ground"
        return estimate.map {
            "About \(Units.duration(hours: $0.time / 3600))\(ground), there at about \(Units.clock($0.finish))."
        }
    }

    /// "1.1 mi back, the way you came."
    private static func back(_ guidance: Guidance) -> String? {
        guard let way = guidance.wayBack else { return nil }
        let side: String? = guidance.turnBack.flatMap {
            switch abs($0) {
            case 120...: "the way you came"
            case _ where guidance.isNearClosed: nil
            case ...60: "straight on"
            default: $0 < 0 ? "to the left" : "to the right"
            }
        }
        return "\(Units.short(way.length)) back\(side.map { ", \($0)" } ?? "")."
    }

    private static func toTrail(
        _ to: Guidance.ToTrail?, _ guidance: Guidance
    ) -> (sign: Sign?, turn: Double, text: String?) {
        let what = guidance.isOwnWay ? "Your route" : "The trail"
        switch to {
        case .toward(let trail, let isCloserPartClosed):
            let but = guidance.isAllClosed ? ", but listed as closed" : ""
            let closer = isCloserPartClosed ? " The part closer to you is closed." : ""
            return (
                trail.turn.map { _ in .arrow }, trail.turn.map(eighth) ?? 0,
                "\(what) is \(way(trail))\(but).\(closer)"
            )
        case .pastClosed(let distance):
            return (.closed, 0, "\(what) is \(Units.short(distance)) away, past a closed part. Stay off that part.")
        case .unplacedClosure(let distance):
            return (
                .closed, 0,
                "The trail is \(Units.short(distance)) away. A part of it is closed, and we can’t show where."
            )
        case .closed: return (.closed, 0, "The trail is listed as closed.")
        case nil: return (nil, 0, nil)
        }
    }

    /// "200 ft to your left", or "200 ft northwest" while nobody knows which way the hiker is facing.
    private static func way(_ to: Guidance.Toward) -> String {
        "\(Units.short(to.distance)) \(side(to))"
    }

    static func side(_ to: Guidance.Toward) -> String {
        switch to.turn.map(eighth) {
        case nil: Units.direction(to.bearing)
        case 0?: "straight ahead"
        case let turn? where abs(turn) == 180: "behind you"
        case let turn?: turn < 0 ? "to your left" : "to your right"
        }
    }

    /// The nearest of eight directions, so that an arrow doesn't tremble.
    static func eighth(_ turn: Double) -> Double { (turn / 45).rounded() * 45 }
}

extension HikeRecording {
    /// Why it was ended when the app was opened: `began(on:)` is false.
    var endedOnOtherTrails: String {
        "TrailGood’s trails were updated during your hike on \(hikeName), so the hike was ended and saved."
    }
}

extension HikeRecording {
    /// In a sentence: "your hike on Bell Falls Trail". One without a trail has no name that fits there.
    var yourHike: String { hasNoTrail ? "your hike" : "your hike on \(hikeName)" }
}
