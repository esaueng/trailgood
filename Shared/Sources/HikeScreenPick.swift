import Foundation

/// How the watch looks during a hike. The hiker picks one, as they pick a watch face, there or in Settings on the iPhone.
enum HikeScreen: String, Codable, CaseIterable, Identifiable {
    /// The walk around the edge, the map and one number.
    case ring
    /// The map over the whole screen, with two numbers.
    case map
    /// One number, and the climb of the walk.
    case number

    var id: Self { self }

    var name: String {
        switch self {
        case .ring: "Ring"
        case .map: "Map first"
        case .number: "Big number"
        }
    }

    /// What was picked last, on either device.
    static let choice = Setting<HikeScreenPick>("hikeScreen") { HikeScreenPick(.ring, at: 0) }
}

/// A hike screen and when it was picked: the watch and the iPhone can both pick one, and the newest counts.
struct HikeScreenPick: Hashable, Sendable {
    var screen: HikeScreen
    /// Unix seconds.
    var at: Double

    init(_ screen: HikeScreen, at time: Double) { (self.screen, at) = (screen, time) }

    /// Two at the same moment are told apart too, so that both devices end up with the same.
    func isNewer(than other: HikeScreenPick) -> Bool {
        at == other.at ? screen.rawValue > other.screen.rawValue : at > other.at
    }
}

extension HikeScreenPick: Codable {
    private enum CodingKeys: CodingKey { case screen, at }

    init(from decoder: Decoder) throws {
        // The first version kept only which one.
        if let screen = try? decoder.singleValueContainer().decode(HikeScreen.self) {
            self.init(screen, at: 0)
            return
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            try values.decode(HikeScreen.self, forKey: .screen), at: try values.decode(Double.self, forKey: .at))
    }
}

extension Setting where Value == HikeScreenPick {
    /// The hiker picks one here. It is newer than all that is known, whatever the clock of the other device said.
    func pick(_ screen: HikeScreen, at now: Double = Date.now.timeIntervalSince1970) {
        value = HikeScreenPick(screen, at: isChosen ? max(now, value.at + 0.001) : now)
    }

    /// The other device has said which one was picked there.
    func take(_ other: HikeScreenPick) { if !isChosen || other.isNewer(than: value) { value = other } }
}
