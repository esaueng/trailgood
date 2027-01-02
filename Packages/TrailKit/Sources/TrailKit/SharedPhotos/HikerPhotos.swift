import Foundation

/// Photos that hikers share with each other. share/README.md, "Photos for other hikers", has the contract.
public enum HikerPhotos {
    /// While it is false nothing of this is in the app: no button, no setting, no text, and nothing is read, written, sent or asked for.
    /// Only the owner switches it on, once the law, the privacy policy and the service are ready, and the page with the rules is there.
    public static let isLive = false

    /// The rules for photos, also for whoever doesn't have the app. Its parts have the names that `site/public/photos.html` gives them.
    public static let rules = "https://trailgood.app/photos"

    /// The number of the text with which the app asks before the first photo goes. Another one as soon as another company gets the photos.
    public static let asked = 1
}
