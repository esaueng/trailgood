import Foundation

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

    static func id(_ key: String, in message: [String: Any]?) -> UUID? {
        (message?[key] as? String).flatMap(UUID.init)
    }
}
