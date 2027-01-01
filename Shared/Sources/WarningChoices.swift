import Foundation
import TrailKit

/// Which warnings the hiker wants. The one for a closed part isn't here, as nobody can turn it off.
struct WarningChoices: Hashable, Sendable {
    /// Off the trail, and off their own route. The band says so all the same.
    var offTrail = true
    /// It gets dark before they are back.
    var dark = true
    /// Rain or a storm comes. Not on the watch, which has no weather.
    var rain = true
    /// Where the walk turns off. The screen says so all the same.
    var turns = true
    /// The battery gets low, each device for its own.
    var battery = true
    /// Only on the iPhone. It vibrates without it too, and on the watch the sound goes with the tap.
    var sound = true

    var kinds: Set<Caution.Kind> {
        Set([dark ? .dark : nil, rain ? .weather : nil, battery ? .battery : nil].compactMap(\.self))
    }

    /// Whether to tell the hiker about something the tracker has noticed.
    func wants(_ event: HikeTracker.Event) -> Bool { offTrail || ![.offTrail, .offRoute].contains(event) }

    /// In one line of Settings: "On", or "2 of 5 on".
    var summary: String {
        let all = [offTrail, turns, dark, rain, battery]
        let on = all.count { $0 }
        return on == all.count ? "On" : on == 0 ? "Only for closed parts" : "\(on) of \(all.count) on"
    }

    /// For Settings to change. The watch gets it from the iPhone.
    static let choice = Setting<WarningChoices>("warnings") { WarningChoices() }
}

/// It also comes from another version of the app, on the other device. A warning this one doesn't find there is on.
extension WarningChoices: Codable {
    private enum CodingKeys: CodingKey { case offTrail, turns, dark, rain, battery, sound }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys) -> Bool { (try? values.decode(Bool.self, forKey: key)) ?? true }
        (offTrail, dark, rain) = (read(.offTrail), read(.dark), read(.rain))
        (turns, battery, sound) = (read(.turns), read(.battery), read(.sound))
    }
}

/// The words of what is coming, as in the table of DESIGN.md.
extension Caution {
    /// "Dark at about 5:40 PM".
    var title: String {
        switch self {
        case .dark(let at, _): "Dark at about \(Self.clock(at))"
        case .rain(let within, let kinds, _, _):
            "\(Self.capital(Forecast.name(of: kinds)))\(Forecast.isLong(within) ? " likely" : "") \(Forecast.at(within))"
        case .thunder(let within, _, _): "Thunder possible \(Forecast.at(within))"
        case .alert(let alert): alert.event
        case .battery: "\(ThisDevice.name) battery is low"
        }
    }

    /// "The way back takes about 1¼ hours."
    var line: String {
        switch self {
        // Without a way back, how long they were out is all there is to go by.
        case .dark: wayBack ?? "That’s in about as long as you’ve been out."
        case .rain(_, _, let made, _), .thunder(_, let made, _):
            sentences("Forecast from \(Units.hour(made, seenAt: .now)).")
        case .alert(let alert):
            "\(alert.to.map { "Until \(Units.hour($0, seenAt: .now)), from " } ?? "From ")\(alert.source)."
        case .battery(let level, _): sentences("\(Self.percent(level)) left.")
        }
    }

    /// On the wrist, over a number.
    var brief: (title: String, number: String?) {
        switch self {
        case .dark(let at, _): ("Dark at about", Self.clock(at))
        // One hour can be named. Of six nobody knows which, so it is only the number of the first.
        case .rain(let within, let kinds, _, _):
            (
                "\(Self.capital(Forecast.name(of: kinds))) \(Forecast.isLong(within) ? "some time after" : "at about")",
                Units.hour(within.start)
            )
        case .thunder(let within, _, _):
            ("Thunder \(Forecast.isLong(within) ? "some time after" : "at about")", Units.hour(within.start))
        case .alert(let alert): (alert.event, nil)
        case .battery(let level, _): ("Battery low", Self.percent(level))
        }
    }

    /// "The way back takes about 35 min." Nil when nobody knows.
    var wayBack: String? {
        switch self {
        case .dark(_, let back), .rain(_, _, _, let back), .thunder(_, _, let back), .battery(_, let back):
            back.map { "The way back takes about \(Units.duration(hours: $0 / 3600))." }
        case .alert: nil
        }
    }

    private func sentences(_ first: String) -> String { [first, wayBack].compactMap(\.self).joined(separator: " ") }
    private static func clock(_ time: Date) -> String {
        // The sky doesn't keep to the minute.
        Units.clock((time.timeIntervalSince1970 / 300).rounded(.down) * 300)
    }
    private static func percent(_ level: Double) -> String { "\(Int((level * 100).rounded()))%" }
    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
