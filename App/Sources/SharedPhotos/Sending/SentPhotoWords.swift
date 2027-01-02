import Foundation
import TrailKit

/// What the app says about photos that go to other hikers. The privacy policy has to say the same before any of this is switched on.
enum SentPhotoWords {
    // MARK: Before the first one

    /// Who gets a photo to check it, before anybody else sees it. Only here. With another company the question is another one, so
    /// `HikerPhotos.asked` has to get another number then.
    static let companies = ["Cloudflare"]

    static var allCompanies: String {
        companies.count < 2
            ? companies.joined() : "\(companies.dropLast().joined(separator: ", ")) and \(companies.last ?? "")"
    }

    /// The question with the number 1. Whatever is changed in it that matters to the hiker needs the next number.
    static let question: [(sign: String, text: String)] = [
        (
            "camera",
            "Only photos you took yourself. You let TrailGood show them to other hikers until you take them back."
        ),
        ("person.slash", "No children, and nobody who hasn’t agreed, not even small in the background."),
        (
            "checkmark.shield",
            "Before others see a photo, a computer model at \(allCompanies) checks it. Then a person at TrailGood looks at it."
        ),
        (
            "arrow.uturn.backward",
            "You can take a photo back at any time, and then it’s deleted. Only one that may be against the law can be kept even then, together with your other photos, and reported to the authorities."
        ),
    ]

    /// One tap further.
    static let more: [(name: String, text: String)] = [
        (
            "What goes",
            "The picture as you see it here, the trail, a spot on it, and the month. Not your name, the day, or the rest of your hike."
        ),
        (
            "Who looks at it",
            "First a computer model at \(allCompanies), which can be wrong. Then a person at TrailGood looks at every photo before others see it."
        ),
        (
            "How long it takes",
            "It can take a few days until others see your photo. “Your data” in Settings says how it stands."
        ),
        (
            "How to take it back",
            "On this hike’s page, or in Settings under “Your data”. It goes from other iPhones with their next look for new photos. Whoever has made a picture of it keeps that."
        ),
        // The law wants this said to whoever agrees to something here (47 U.S.C. § 230(d)).
        (
            "For parents",
            "There are parental controls for phones and the internet that help to keep things from children. The rules say where to find some."
        ),
    ]

    /// Right over the button that sends.
    static func promise(_ count: Int) -> String {
        "By sending you agree to the rules, and confirm that you’re 18 or older and took \(count == 1 ? "this photo" : "these photos") yourself."
    }

    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }

    // MARK: Ready or not

    static func trouble(_ trouble: PhotosToSend.Trouble) -> String {
        switch trouble {
        case .place(.notKnown): "No place"
        case .place(.farFromTrails): "Not on a trail"
        case .place(.unread): "Trails not read"
        case .month: "Wrong date"
        }
    }

    /// Under the pictures, for each of those that are there.
    static func why(_ trouble: PhotosToSend.Trouble) -> String {
        switch trouble {
        case .place(.notKnown): "“No place”: we don’t know where on the hike it was taken, so we can’t show it there."
        case .place(.farFromTrails):
            "“Not on a trail”: it was taken more than \(Units.isMetric ? "50 m" : "160 ft") from any trail we know."
        case .place(.unread): "“Trails not read”: the trails around it can’t be read right now. Try again later."
        case .month: "“Wrong date”: the date of the photo can’t be right."
        }
    }

    static func problem(_ problem: ReadyPhoto.Problem) -> String {
        switch problem {
        case .isNoPicture: "This photo can’t be read."
        case .isTooSmall: "This photo is too small or too narrow to send."
        }
    }

    /// What the app has done by itself, and that it can't be relied on.
    static func blurred(_ blurs: [PhotoBlur], wasLookedAt: Bool) -> String {
        if !wasLookedAt {
            return "We couldn’t look for faces and number plates in this photo. Look closely, and blur them yourself."
        }
        let found = blurs.count { $0.isFound }
        let what =
            switch found {
            case 0: "We found no face or number plate."
            case 1: "We blurred 1 spot that looks like a face or a number plate."
            default: "We blurred \(found) spots that look like faces or number plates."
            }
        return "\(what) We can miss some, so look closely."
    }

    /// "2026-12" as "December 2026".
    static func month(_ month: String) -> String {
        guard let date = try? Date("\(month)-15", strategy: .iso8601.year().month().day()) else { return month }
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = .gmt
        return date.formatted(style)
    }

    // MARK: Deleting

    /// For the question before hikes are deleted, or a photo is removed. Nil when others have none of them.
    ///
    /// - Parameters:
    ///   - ofAnother: Those that were sent with another Apple Account.
    static func beforeDeleting(_ entries: [SentPhotos.Entry], ofAnother: [SentPhotos.Entry] = []) -> String? {
        func count(_ entries: [SentPhotos.Entry]) -> Int {
            entries.count { $0.state != .takingBack && !$0.state.isOver }
        }
        let later = count(ofAnother)
        return switch (count(entries), later) {
        case (0, _): nil
        case (1, 0): "The photo you sent to other hikers is taken back too."
        case (1, _):
            "The photo you sent to other hikers is taken back too, once you sign in with the Apple Account you sent it with."
        case (let all, 0): "The \(all) photos you sent to other hikers are taken back too."
        case (let all, _) where all == later:
            "The \(all) photos you sent to other hikers are taken back too, once you sign in with the Apple Account you sent them with."
        case (let all, _):
            "The \(all) photos you sent to other hikers are taken back too. For \(later) of them you first have to sign in with the other Apple Account you sent them with."
        }
    }

    // MARK: A damaged list

    /// The same question, while every photo is being taken back anyway.
    static let allGo = "All the photos you sent to other hikers are being taken back too."
    static let isLost =
        "The list of your photos on this iPhone was damaged. You may have deleted some of them already, so we’re taking all of them back. After that you can send them again."
    static let wasLost =
        "The list of your photos on this iPhone was damaged, so we took back what you had sent. You can send photos again from the page of a hike."

    // MARK: Another Apple Account

    /// On the line of one that was sent with it.
    static func ofAnother(_ state: SentPhotos.State) -> String {
        state == .takingBack
            ? "It may still be there until you sign in with the Apple Account you sent it with."
            : "You sent it with another Apple Account, so we can’t tell how it stands."
    }
    static let needsOther =
        "Some of this waits for another Apple Account. You sent it with that one, so only that one can take it back."
}

extension SentPhotos.State {
    /// On a line, and under a picture.
    var short: String {
        switch self {
        case .sending: "Not sent yet"
        case .waiting: "Waiting"
        case .published: "Shown to others"
        case .hidden: "Hidden while we look at it"
        case .refused: "Can’t be used"
        case .notTaken: "Not sent"
        case .takingBack: "Taking it back"
        }
    }

    /// What that means, or why. The sentences for what the check found are those of `share/photos/words.js`.
    var long: String {
        switch self {
        case .sending: "While it’s open, TrailGood tries again about once a minute, but never during a hike."
        case .waiting: "Your photo is waiting to be checked. Nobody else can see it yet."
        case .published: "Your photo is checked. Others see it after their next update."
        case .hidden: "Another hiker reported it. Others don’t get it until we have looked at it."
        case .refused(let reason): Self.reasons[reason] ?? Self.cannotBeUsed
        case .notTaken(let trouble):
            switch trouble {
            case .tooMany:
                "You have 100 photos there already, or 30 that wait. Take one back, or try again when some are checked."
            case .blocked: "We don’t take photos from your account any more."
            case .ask: "What you agree to before sending has changed. Pick it again to read it."
            case .leaving:
                "It was still waiting when you asked to delete your account. To send it after all, pick it again."
            case .other:
                "Our server didn’t take it. Get the newest TrailGood from the App Store, and then try again."
            }
        case .takingBack: "It may still be there until this has worked."
        }
    }

    /// Without a reason that this app knows. Also for a photo that is held, as the app must not say what for.
    static let cannotBeUsed = "We can’t use this photo. Pick another one."

    /// Never accuse: the check can be wrong, and most of these happen by mistake.
    static let reasons = [
        "file":
            "The app didn’t get this photo ready the right way, so we didn’t take it. Look for a new version of TrailGood.",
        "sexual": "This photo seems to show something that isn’t for everyone. Pick another one.",
        "violence": "This photo seems to show somebody or something badly hurt. Pick another one.",
        "hate": "There seems to be a sign or a word in this photo that insults people. Pick another one.",
        "child": "There seems to be a child in this photo. Pick one without children.",
        "person": "There is a face in this photo that can be recognized. Blur it or pick another one.",
        "plate": "There is a number plate in this photo that can be read. Blur it or pick another one.",
        "home": "This photo seems to show somebody’s home or address. Pick another one.",
        "papers":
            "There is a paper or a screen in this photo with something personal on it. Blur it or pick another one.",
        "weapons": "This photo seems to be about a weapon, alcohol, tobacco or drugs. Pick one of the trail.",
        "advertising": "This photo looks like advertising. Pick one of the trail.",
        "elsewhere": "This photo doesn’t seem to be about a trail. Pick one that helps others on the way.",
        // These aren't from the check.
        "place": "This photo doesn’t seem to be from that spot on the trail. Move the spot or pick another one.",
        "double": "There is a photo like this one already. Pick another one.",
        "copyright": "Somebody told us that this photo is theirs. Pick one you took yourself.",
    ]
}
