import Foundation
import TrailKit

/// The one thing the watch says: a sign, a word, a number and what that counts to. The words and rules are those of the
/// band on the phone.
struct WristText: Equatable {
    let tone: BandText.Tone
    private(set) var sign: Sign?
    /// How far the arrow turns, degrees. Up is straight on.
    private(set) var turn = 0.0
    private(set) var title: String
    private(set) var number: String?
    private(set) var note: String?
    /// Which way the number leads, on a trail that is closed from end to end: the sign is taken there.
    private(set) var way: Double?
    /// A closed part that something else goes before. It is never left out.
    private(set) var closed: String?
    /// The next turn, while something else is what the number says.
    private(set) var ahead: Ahead?
    /// The number and the arrow are about the next turn.
    private(set) var isTurn = false
    /// What of a turn is worth saying aloud again.
    private var news: String?
    /// VoiceOver says it all again when this is another one.
    var saidAgain: String { news ?? title }

    struct Ahead: Equatable {
        /// Degrees from straight on.
        var arrow: Double
        /// "0.4 mi"
        var distance: String
        /// "Left in 0.4 mi"
        var spoken: String
    }

    init(_ issue: HikeSession.Issue) {
        let band = BandText(issue)
        (tone, sign, title, note) = (band.tone, band.sign, band.title, band.line)
    }

    /// - Parameter facing: Which way the hiker faces, degrees true, when the watch knows.
    init(_ guidance: Guidance, _ estimate: Estimate?, facing: Double?) {
        let band = BandText(guidance, estimate)
        (tone, sign, turn, title) = (band.tone, band.sign, band.turn, band.title)
        closed = BandText.nearby(guidance)
        if let caution = guidance.caution, BandText.isCalm(guidance) {
            (title, number) = caution.brief
            note = number == nil ? caution.line : caution.wayBack
            // What to do next goes before how long the way back would be.
            if let next = guidance.turn, next.isNear { note = TurnWords(next).title }
            return
        }

        let back = guidance.wayBack
        let toStart = guidance.isParkingAtStart ? "to the parking" : "to the start"
        let noWayBack =
            guidance.hasClosedPart
            ? "We know no way back that avoids the closed part." : "We know no way back along the trail."
        /// An arrow is rough, so there is none close to a closed part.
        var turnBack: Double? {
            guard !guidance.isNearClosed, !guidance.isAtStart, let facing, let way = back?.heading else { return nil }
            return BandText.eighth(TrailGraph.turn(from: facing, to: way))
        }

        switch guidance.now {
        case .paused, .gpsLost, .finding: note = band.line
        case .driving: note = "You seem to be driving, so nothing is counted."
        case .onClosed:
            // In few words, or it wouldn't fit on the smallest watch.
            note = "Leave it, and follow posted signs. We know no way back around it."
        case .closedAhead(let distance, let turnsAround):
            title = "Closed ahead"
            (number, note) = (Units.short(distance), turnsAround ? "turn around" : "don’t go past it")
        case .back: note = guidance.isParkingAtStart ? "This is the parking." : "This is where you started."
        case .offTrail(let toTrail), .notReached(let toTrail): point(to: toTrail, guidance)
        case .wayBack(_, let turn):
            let time = estimate.map { ", about \(Units.duration(hours: $0.time / 3600))" }
            let ground = guidance.forecast?.isClimbKnown == true || time == nil ? "" : " on level ground"
            (number, note) = (back.map { Units.short($0.length) }, "\(toStart)\(time ?? "")\(ground)")
            if guidance.isAllClosed { (sign, way) = (.closed, turn.map(BandText.eighth)) }
        case .wayBackOnMap: (number, note) = (back.map { Units.short($0.length) }, "\(toStart), on the yellow line")
        case .allClosed:
            // On one line, as the title of what is closed on the smallest watch.
            title = "Trail closed"
            (number, note, way) = (back.map { Units.short($0.length) }, "\(toStart). Follow posted signs.", turnBack)
        case .onTrail, .routeEnd:
            if guidance.isAtStart {
                note = "You’re at the start."
            } else if let back {
                (number, note) = (Units.short(back.length), toStart)
                if let turnBack, guidance.now == .onTrail { (sign, turn) = (.arrow, turnBack) }
            } else {
                note = noWayBack
            }
        case .onOwnWay(let straight):
            if guidance.isAtStart {
                note = "You’re at the start."
            } else if let back {
                (number, note) = (Units.short(back.length), toStart)
                if let turnBack, closed == nil { (sign, turn) = (.arrow, turnBack) }
            } else if closed != nil {
                // A straight line could lead right over it.
                note = band.line
            } else if let straight {
                (number, note) = (
                    Units.short(straight.distance), "to the start, \(BandText.side(straight)), in a straight line"
                )
            }
        case .onRoute(let place):
            // No arrow: that would lead back, and the number is what is still ahead.
            let time = estimate.map { ", about \(Units.duration(hours: $0.time / 3600))" }
            let ground = place.isClimbKnown || time == nil ? "" : " on level ground"
            (number, note) = (Units.short(place.left), "left\(time ?? "")\(ground)")
            if let next = guidance.turn {
                let words = TurnWords(next)
                news = words.news
                if next.isNear {
                    (title, number, note, isTurn) = (words.word, words.distance, words.brief, true)
                } else {
                    (sign, turn, title) = (.tick, 0, guidance.isOwnRoute ? "On your route" : "On the trail")
                    ahead = words.arrow.map { Ahead(arrow: $0, distance: words.distance, spoken: words.title) }
                }
            }
        case .offRoute: note = band.line
        }
        if let later = BandText.later(guidance) {
            note = note.map { $0.hasSuffix(".") ? "\($0) \(later)" : "\($0). \(later)" } ?? later
        }
        if closed != nil, note?.contains(closed ?? "") == true { closed = nil }
    }

    private mutating func point(to trail: Guidance.ToTrail?, _ guidance: Guidance) {
        switch trail {
        case .toward(let to, let isCloserPartClosed):
            number = Units.short(to.distance)
            note =
                BandText.side(to)
                + (guidance.isAllClosed
                    ? ", but listed as closed" : isCloserPartClosed ? ". The part closer to you is closed." : "")
        case .pastClosed(let distance):
            (number, note) = (Units.short(distance), "away, past a closed part. Stay off that part.")
        case .unplacedClosure(let distance):
            (number, note) = (Units.short(distance), "away. A part of it is closed, and we can’t show where.")
        case .closed: note = "The trail is listed as closed."
        case nil: break
        }
    }

    /// For VoiceOver. An arrow says what it shows, when the words don't.
    var spoken: String {
        if isTurn { return [title, number, note, closed].compactMap(\.self).joined(separator: ", ") }
        let direction = sign == .arrow ? turn : way
        let side: String? =
            switch direction {
            case nil: nil
            case 0?: "straight on"
            case let turn? where abs(turn) >= 180: "behind you"
            case let turn?: turn < 0 ? "to your left" : "to your right"
            }
        let isSaid = note.map { note in side.map { note.hasPrefix($0) } ?? true } ?? false
        // The sign alone says it to those who see it.
        let isClosedSaid = [title, note, closed].contains { $0?.localizedCaseInsensitiveContains("closed") == true }
        let signed = sign == .closed && !isClosedSaid ? "The trail is listed as closed." : nil
        return [ahead?.spoken, title, number, note, isSaid || title == "Off the trail" ? nil : side, closed, signed]
            .compactMap(\.self).joined(separator: ", ")
    }
}
