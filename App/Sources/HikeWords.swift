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
