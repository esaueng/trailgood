import Foundation

/// The link to a trail, to send to someone. It opens the app, or its page on the website for whoever doesn't have it.
///
/// Which trail it is stands after the #. A browser never sends that part, so not even our own server learns it.
public enum TrailLink {
    public static func url(_ trail: Hike.ID) -> URL {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.path, parts.fragment) = ("https", "trailgood.app", "/trail", trail)
        guard let url = parts.url else { preconditionFailure("Every text can be the last part of a link") }
        return url
    }

    /// Nil when the link is for something else.
    public static func trail(_ url: URL) -> Hike.ID? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), parts.scheme?.lowercased() == "https",
            parts.host?.lowercased() == "trailgood.app", parts.path == "/trail" || parts.path == "/trail/",
            let trail = parts.fragment, !trail.isEmpty
        else { return nil }
        return trail
    }
}
