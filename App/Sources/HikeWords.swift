import Foundation
import TrailKit

/// What the app says about a finished hike. The texts are made when they are read, so they are in the units the hiker has chosen.
extension HikeReview {
    /// One line of the pace mile by mile.
    struct Row: Identifiable, Hashable {
        let id: Int
        /// "Mile 2", or "Last 0.4 mi".
        let title: String
        /// "26:15", or "2.3" when the hiker likes a speed. `Units.paceName` goes over all of them.
        let pace: String
        /// How fast it was against the fastest part, 0 to 1, for a bar.
        let share: Double
        /// "Mile 2, 26 minutes 15 seconds a mile".
        let spoken: String
    }

    /// Only right while the parts are miles or kilometers as `Units` has them now: see `AppModel.review(of:)`.
    var rows: [Row] {
        let fastest = parts.map(\.pace).min() ?? 0
        return parts.enumerated().map { index, part in
            let title =
                part.isWhole
                ? "\(Units.isMetric ? "Kilometer" : "Mile") \(index + 1)" : "Last \(Units.long(part.to - part.from))"
            return Row(
                id: index, title: title, pace: Units.pace(part.pace, exactly: true),
                share: part.pace > 0 ? fastest / part.pace : 0,
                spoken: "\(Units.spoken(title)), \(Units.paceSpoken(part.pace, exactly: true))")
        }
    }
}

extension HikeReview.Climbed {
    /// "310 ft".
    var text: String { Units.height(up) }

    /// "up in all, by the trails’ heights". What `text` is, as neither is measured on the ground.
    var label: String {
        switch source {
        case .trails: "up in all, from the heights of the trails"
        case .gps: "up in all, from GPS"
        }
    }
}

extension PaceLesson {
    /// "Your pace is now 2.5 mph, from this hike and 8 others."
    var text: String {
        switch result {
        case .learned(let others):
            let from = "this hike\(others == 0 ? "" : " and \(others) other\(others == 1 ? "" : "s")")"
            return isSetByHand
                ? "You’ve set your pace yourself, so it stays. From \(from) it would be \(Units.speed(pace.level))."
                : "Your pace is now \(Units.speed(pace.level)), from \(from)."
        case .tooShort: return "This hike was too short to learn your pace from."
        case .unusual:
            return "This hike was much slower or faster than you usually are, so it doesn’t change your pace."
        case .twin: return "Your other recording of this hike counts for your pace, so this one doesn’t."
        }
    }
}

extension HikeYear {
    /// "12 hikes, 43.2 mi, 3,410 ft up". The climb is left out unless it is known for all of them.
    var text: String {
        ["\(hikes) \(hikes == 1 ? "hike" : "hikes")", Units.long(distance), climb.map { "\(Units.height($0)) up" }]
            .compactMap(\.self).joined(separator: ", ")
    }
}

extension HikeStore.Export {
    /// "12 hikes, each in a GPX file with its name, line and times. 1 hike has no line, so it has no file."
    var text: String {
        let made =
            files.isEmpty
            ? "There is no hike to save as a file."
            : "\(hikes(files.count)), \(files.count == 1 ? "" : "each ")in a GPX file with its name, line and times."
        let empty =
            withoutLine.isEmpty
            ? nil
            : withoutLine.count == 1
                ? "1 hike has no line, so it has no file."
                : "\(withoutLine.count) hikes have no line, so they have no file."
        let names = failed.map { "\($0.hikeName) on \(Units.day(Date(timeIntervalSince1970: $0.startedAt)))" }
        let missing = names.isEmpty ? nil : "Couldn’t save \(names.formatted(.list(type: .and))). Try again."
        return [made, empty, missing].compactMap(\.self).joined(separator: " ")
    }
}

extension DeletedHikes {
    /// "12 hikes are deleted." And what is still there, where, and what to do about it.
    var text: String {
        let count = gone.count
        let done = count == 0 ? nil : "\(hikes(count)) \(count == 1 ? "is" : "are") deleted."
        let stuck = left.isEmpty ? nil : "\(hikes(left.count)) couldn’t be deleted. Try again."
        let health =
            leftForHealth.isEmpty
            ? nil
            : "\(hikes(leftForHealth.count)) couldn’t be removed from Apple Health, so \(leftForHealth.count == 1 ? "it’s" : "they’re") still in TrailGood too. Check in Settings that TrailGood may add hikes there, then try again."
        let maybe =
            maybeInHealth == 0
            ? nil
            : "\(hikes(maybeInHealth)) may still be in Apple Health. If you see \(maybeInHealth == 1 ? "it" : "them") there, delete \(maybeInHealth == 1 ? "it" : "them") in the Health app."
        let all = [done, stuck, health, maybe].compactMap(\.self)
        return all.isEmpty ? "There was no hike to delete." : all.joined(separator: " ")
    }
}

extension HikeYear {
    /// "2025: 14 hikes, 52 mi, 6,200 ft up".
    var summary: String {
        let all = [hikes == 1 ? "1 hike" : "\(hikes) hikes", Units.far(distance), climb.map { "\(Units.height($0)) up" }]
        return "\(year): \(all.compactMap(\.self).joined(separator: ", "))"
    }
}

/// What "Your pace" comes from, in one line.
extension PersonalPace {
    var source: String {
        if basis.isSetByHand { return "Set by you" }
        if basis.hikes == 0 { return "The usual pace, until you’ve been on a few hikes" }
        return "Learned from \(basis.hikes == 1 ? "1 hike" : "\(basis.hikes) hikes")"
    }

    /// s for each metre, from miles or kilometers an hour, and back.
    static func fromHour(_ speed: Double) -> Double { 3600 / (speed * Units.longUnit) }
    static func inAnHour(_ level: Double) -> Double { 3600 / level / Units.longUnit }
}

private func hikes(_ count: Int) -> String { "\(count) hike\(count == 1 ? "" : "s")" }
