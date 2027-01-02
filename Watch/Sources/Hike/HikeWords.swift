import Foundation
import SwiftUI
import TrailKit

/// What a hike screen says, in its places: next to the clock, over the number, the number, and under it.
struct HikeWords: Equatable {
    let text: WristText
    /// Next to the clock, with the sign. Nil where it would be too long, and then it is over the number.
    var header: String?
    var title: String?
    var number: String?
    /// All of what goes under the number.
    var note: String?
    /// The same in few words, where there is a time next to it, and that time.
    var short: String?
    var time: String?
    /// "~50 min", as it stands over its name.
    var aboutTime: String? { time.map { "~\($0)" } }
    var timeName: String?
    /// The note for where the time has no room next to the number: "to the parking, about 50 min". It doesn't always have it.
    var noteWithTime: String? {
        guard let short, let time else { return note }
        guard let note, note.hasPrefix(short) else { return "\(short), about \(time)" }
        return note.hasPrefix("\(short), about ") ? note : "\(short), about \(time)\(note.dropFirst(short.count))"
    }
    /// A line in red, over the number.
    var closed: String?
    /// The same in two or three words, for the pages that have no room for the note. Nil when the title says it.
    private(set) var closedInShort: String?
    /// All is well, and the tick or the arrow next to the clock and the color say so. Then there are no words for it.
    private(set) var isCalm = false
    /// What needs no words.
    private static let calm: Set = ["On the trail", "On your route", "Keep going", "Hiking"]

    /// - Parameters:
    ///   - closedIn: How far it is along the walk to the closed part, m, when that is known.
    ///   - lastSeen: How long nobody has known where the hiker is, s.
    init(
        _ text: WristText, _ guidance: Guidance?, _ estimate: Estimate?, closedIn: Double? = nil,
        lastSeen: Double? = nil
    ) {
        self.text = text
        (number, note, closed) = (text.number, text.note, text.closed)
        (header, title) = Self.isBelow(text) ? (nil, text.title) : (text.title, nil)
        guard let guidance else { return }

        if guidance.now == .gpsLost {
            (header, title) = ("No GPS", "Looking for you")
            note = lastSeen.map(Self.lastSeen) ?? text.note
        }
        if closed == nil, text.tone != .red, guidance.hasClosedPart, !guidance.isAllClosed, guidance.now != .paused,
            !text.saysClosed
        {
            closed = closedIn.map { "Closed in \(Units.short($0))" } ?? "Partly closed"
        }
        closedInShort = shortly(guidance)
        isCalm = BandText.isCalm(guidance) && guidance.caution == nil && (text.isTurn || Self.calm.contains(text.title))
        // The time is for all of the walk, and the number isn't.
        guard !text.isTurn else { return }
        guard guidance.caution == nil || !BandText.isCalm(guidance), let estimate else { return }
        // Else it is one for level ground, which takes more words than there is room for in two columns.
        guard guidance.forecast?.isClimbKnown == true else { return }
        let start = guidance.isParkingAtStart ? "to the parking" : "to the start"
        switch guidance.now {
        case .onRoute: (short, timeName) = ("left", "to go")
        case .wayBack where !guidance.isAllClosed: (short, timeName) = (start, "to go")
        case .onTrail where number != nil, .onOwnWay where number != nil:
            (short, timeName) = (start, "back")
        default: return
        }
        time = Units.duration(hours: estimate.time / 3600, brief: true)
    }

    /// Whatever of it is about something closed, and never more than that says.
    private func shortly(_ guidance: Guidance) -> String? {
        guard (header ?? title)?.localizedCaseInsensitiveContains("closed") != true else { return nil }
        // That one has a distance and a direction in it.
        if let closed { return closed == text.closed ? "Closed part nearby" : closed }
        guard text.saysClosed else { return nil }
        guard !guidance.isAllClosed else { return "Listed as closed" }
        switch guidance.now {
        case .offTrail(.toward(_, isCloserPartClosed: true)), .notReached(.toward(_, isCloserPartClosed: true)):
            return "Closer part closed"
        case .offTrail(.pastClosed), .notReached(.pastClosed): return "Past a closed part"
        case .offTrail(.closed), .notReached(.closed): return "Listed as closed"
        // Nobody can show where, or there is no way back that avoids it.
        default: return "Partly closed"
        }
    }

    /// Without a number the words are what there is to read, and they are large.
    private static func isBelow(_ text: WristText) -> Bool { text.tone == .ink && text.number == nil }

    /// "Last seen 2 min ago".
    static func lastSeen(_ seconds: Double) -> String {
        seconds < 60 ? "Last seen a moment ago" : "Last seen \(Units.span((seconds / 60).rounded(.down) * 60)) ago"
    }

    /// The same with the title over the number.
    var stacked: HikeWords {
        guard let header, title == nil, !isCalm else { return self }
        var words = self
        (words.header, words.title) = (nil, header)
        return words
    }

    /// For VoiceOver: what the watch says in any case, and what only this screen adds.
    var spoken: String {
        let more = [closed == text.closed ? nil : closed, note == text.note ? nil : note].compactMap(\.self)
        return more.reduce(Units.spoken(text.spoken)) { $0 + ($0.hasSuffix(".") ? " " : ", ") + Units.spoken($1) }
    }

    func color(isDimmed: Bool) -> Color { isDimmed ? color.mix(with: .black, by: 0.3) : color }

    /// Of its header, and of the number where it stands alone.
    var color: Color {
        switch text.tone {
        case .green: .go
        case .amber: .amber
        case .red: .stop
        case .ink: text.sign == .gpsLost ? .care : .ink
        }
    }
}

extension WristText {
    /// Something in it is about a closed part or trail.
    var saysClosed: Bool {
        sign == .closed || [title, note, closed].contains { $0?.localizedCaseInsensitiveContains("closed") == true }
    }
}

/// What is wrong now, for `LoudWarning`. Each has the whole screen once. Under the same words it can say later that something is
/// closed, and that has it once too.
enum Loud: Hashable {
    case offTrail, offRoute
    /// Something that comes later. Two alerts are two warnings.
    case caution(String)
    case closedAhead, onClosed, closedTrail, closedNearby

    /// Nil when all is well.
    init?(_ guidance: Guidance, _ text: WristText) {
        switch (guidance.now, text.tone) {
        case (.closedAhead, _): self = .closedAhead
        case (.onClosed, _): self = .onClosed
        case (_, .red): self = .closedTrail
        case (.offTrail, .amber): self = .offTrail
        case (.offRoute, .amber): self = .offRoute
        case (_, .amber): self = text.sign == .closed ? .closedNearby : .caution(text.title)
        default: return nil
        }
    }

    /// What a warning about something else says of what is closed.
    enum Closed: Hashable {
        /// There is no direction to follow, as the way there goes past it.
        case inTheWay
        /// It is close by, or it is the part of the trail that is closest.
        case nearby

        init?(_ text: WristText) {
            guard text.saysClosed else { return nil }
            self = text.sign == .closed ? .inTheWay : .nearby
        }
    }

    /// Something closed is there until the hiker has dealt with it.
    var stays: Bool {
        switch self {
        case .closedAhead, .onClosed, .closedTrail, .closedNearby: true
        case .offTrail, .offRoute, .caution: false
        }
    }
}

/// A warning with all that it says.
struct Wrong: Equatable {
    let what: Loud
    /// Only of one that isn't about that anyway.
    let closed: Loud.Closed?
    var stays: Bool { what.stays }

    init?(_ guidance: Guidance, _ text: WristText) {
        guard let what = Loud(guidance, text) else { return nil }
        (self.what, closed) = (what, what.stays ? nil : Loud.Closed(text))
    }
}

typealias Loudness = LoudWarning<Loud, Loud.Closed>
