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
    /// With a file from the phone: it has newer trails and closures in it.
    static let edition = "edition"
    /// How fast the hiker usually is, from the phone, which learns that from all hikes. A `PersonalPace` as JSON, in the
    /// context of the app: the watch only ever gets the last one, whenever it is near again. An older watch app takes no
    /// notice, and with an older iPhone app the watch goes by the rule.
    static let pace = "pace"

    static func context(_ pace: PersonalPace) -> [String: Any] {
        (try? JSONEncoder().encode(pace)).map { [Self.pace: $0] } ?? [:]
    }

    static func pace(in context: [String: Any]) -> PersonalPace? {
        (context[Self.pace] as? Data).flatMap { try? JSONDecoder().decode(PersonalPace.self, from: $0) }
    }

    static func id(_ key: String, in message: [String: Any]?) -> UUID? {
        (message?[key] as? String).flatMap(UUID.init)
    }
}
