import Foundation
import TrailKit

extension Route.Shape {
    var text: String {
        switch self {
        case .loop: "loop"
        case .thereAndBack: "there and back"
        case .oneWay: "one way"
        }
    }
}

extension Climb {
    /// Less than this, m, is called flat, as for the trails.
    static let hardlyAny = 30 * 0.3048

    /// "440 ft up".
    var text: String { up < Self.hardlyAny ? "hardly any climb" : "\(Units.height(up)) up" }
}

extension PersonalPace {
    /// What a time is: "about, for you" once the app knows how fast that is.
    func about(isLevel: Bool) -> String {
        let about = basis.hikes > 0 || basis.isSetByHand ? "about, for you" : "about"
        return isLevel ? "\(about), on level ground" : about
    }
}

extension RoutePlan {
    /// Nil when it is more than a day's walk, or when a part of it isn't on a trail we know.
    func time(for pace: PersonalPace) -> TimeForecast? {
        unknown.isEmpty ? pace.forecast(for: route.length, climb: climb) : nil
    }

    /// The first line of a row, as of a trail: "About 1¾ hours · 3.9 mi".
    func lengthLine(for pace: PersonalPace) -> String {
        Self.lengthLine(route.length, time(for: pace))
    }

    static func lengthLine(_ length: Double, _ time: TimeForecast?) -> String {
        let length = Units.long(length)
        return time.map { "About \(Units.duration(hours: $0.time / 3600)) · \(length)" } ?? length
    }

    /// The second one: "Loop, 440 ft up".
    var kindLine: String {
        let kind = route.shape.text
        return [kind.prefix(1).uppercased() + kind.dropFirst(), climb?.text].compactMap(\.self).joined(separator: ", ")
    }

    /// The third: "On 3 trails". Nil when it is on none we know and not the hiker's own way either.
    var trailsLine: String? {
        let trails = along.isEmpty ? nil : along.count == 1 ? "On one trail" : "On \(along.count) trails"
        return own.isEmpty ? trails : trails.map { "\($0) and your own way" } ?? OwnWayText.title
    }
}
