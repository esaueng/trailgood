import Foundation
import TrailKit

/// What the watch and the phone say to each other.
enum HikeLink {
    /// With the file of a finished hike, from the watch: which hike it is.
    static let hike = "hike"
    /// From the phone: it has saved this hike, so the watch need not keep it. With the `workout` that came with it.
    static let saved = "saved"
    /// The workout in Apple Health that the watch has saved a hike as. From the watch with `hike`, when it only came after
    /// the phone had the hike.
    static let workout = "workout"
    /// With `saved`: when the hike was over in the file that this is about, Unix seconds. It can have gone on since on the watch, and
    /// then that must not let go of the rest. An older iPhone app doesn't say it, and has no part in a hike that goes on.
    static let ended = "ended"
    /// With a file from the phone: it has newer trails and closures in it. With it comes the number of the edition as a text, and
    /// `true` from an older app.
    static let edition = "edition"
    /// With a file from the phone: the hiker's own routes and favorites, with the state of the list as a text. And in the context of the watch app, beside what it says
    /// about its trails: which of those it has. An older app on either side takes no notice.
    static let own = "own"
    /// With a file from the phone: the map of a region from close up, with its SHA-256 as a text. Only a watch app that has said something
    /// under `maps` gets one.
    static let map = "map"
    /// In the context of the watch app: a `MapWord` with the maps it has, and those it would take. An older app there says nothing of it. In
    /// the context of the phone app: whether the hiker wants them on the watch, as JSON. After an older phone app the watch takes them, and
    /// that has none to send. As a message from the watch: it has just taken one in. The context alone doesn't open the phone app.
    static let maps = "maps"
    /// In the context of the watch app too: an `AsideWord` with what has stopped it, so that the phone doesn't send that again.
    /// An older phone app takes no notice, and sends it once a day.
    static let aside = "aside"
    /// How fast the hiker usually is, from the phone, which learns that from all hikes. A `PersonalPace` as JSON, in the
    /// context of the app: the watch only ever gets the last one, whenever it is near again. An older watch app takes no
    /// notice, and with an older iPhone app the watch goes by the rule.
    static let pace = "pace"

    /// How the hiker wants to read numbers, a `UnitChoice` as JSON in the same context. An older app on either side takes no
    /// notice, and then the watch has its own.
    static let units = "units"

    /// Which warnings the hiker wants, `WarningChoices` as JSON. The same for an older app.
    static let warnings = "warnings"

    /// Which hike screen the watch shows, a `HikeScreenPick` as JSON. In the context of either app, once somebody has picked one: the
    /// newest counts on both. An older app on either side takes no notice.
    static let hikeScreen = "hikeScreen"

    /// All that the context of the iPhone app can have in it. Whoever sends one has to send all of it, as each replaces the last.
    /// What isn't in it stays on the watch as it was.
    struct Word: Sendable, Equatable {
        var pace: PersonalPace?
        var units: UnitChoice?
        var warnings: WarningChoices?
        var screen: HikeScreenPick?
        /// Whether the maps from close up are wanted on the watch.
        var maps: Bool?

        init(
            pace: PersonalPace? = nil, units: UnitChoice? = nil, warnings: WarningChoices? = nil,
            screen: HikeScreenPick? = nil, maps: Bool? = nil
        ) {
            (self.pace, self.units, self.warnings, self.screen, self.maps) = (pace, units, warnings, screen, maps)
        }

        init(_ context: [String: Any]) {
            func read<Value: Decodable>(_ key: String) -> Value? {
                (context[key] as? Data).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
            }
            (pace, units, warnings) = (read(HikeLink.pace), read(HikeLink.units), read(HikeLink.warnings))
            (screen, maps) = (read(HikeLink.hikeScreen), read(HikeLink.maps))
        }

        /// The same words always give the same bytes: the watch knows those by them that have stopped its app.
        var context: [String: Any] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return [
                HikeLink.pace: pace.flatMap { try? encoder.encode($0) },
                HikeLink.units: units.flatMap { try? encoder.encode($0) },
                HikeLink.warnings: warnings.flatMap { try? encoder.encode($0) },
                HikeLink.hikeScreen: screen.flatMap { try? encoder.encode($0) },
                HikeLink.maps: maps.flatMap { try? encoder.encode($0) },
            ].compactMapValues(\.self)
        }
    }

    static func context(_ pace: PersonalPace) -> [String: Any] { Word(pace: pace).context }
    static func pace(in context: [String: Any]) -> PersonalPace? { Word(context).pace }

    static func time(_ key: String, in message: [String: Any]?) -> Double? {
        (message?[key] as? String).flatMap(Double.init)
    }

    static func id(_ key: String, in message: [String: Any]?) -> UUID? {
        (message?[key] as? String).flatMap(UUID.init)
    }
}
