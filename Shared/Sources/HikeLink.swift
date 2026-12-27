import Foundation

/// What the watch and the phone say to each other.
enum HikeLink {
    /// With the file of a finished hike, from the watch: which hike it is.
    static let hike = "hike"
    /// From the phone: it has saved this hike, so the watch need not keep it.
    static let saved = "saved"

    static func id(_ key: String, in message: [String: Any]?) -> UUID? {
        (message?[key] as? String).flatMap(UUID.init)
    }
}
