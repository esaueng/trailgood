import Foundation
import TrailKit

/// What others can report a route for. The service knows these words.
enum RouteReport: String, CaseIterable {
    case closed, danger, name, other

    var words: String {
        switch self {
        case .closed: "A part is closed or isn’t allowed"
        case .danger: "It’s dangerous"
        case .name: "Its name isn’t right"
        case .other: "Something else"
        }
    }
}

extension RouteOffer.Problem {
    /// Why this route can't be published, in a sentence or two.
    var words: String {
        switch self {
        case .unread: "The trails around this route can’t be read right now. Try again later."
        case .closed: "A part of this route is closed. Others could be led into it, so it can’t be published now."
        case .offTrail:
            "A part of this route isn’t on a trail we know. Only routes that stay on our trails can be published."
        case .mayBePrivate:
            "A part of this route may be on private land. We don’t lead others there, so it can’t be published."
        case .notInMichigan: "This route can’t be published, as TrailGood only has trails in Michigan."
        case .tooShort:
            "This route is too short to publish. It takes at least \(Units.isMetric ? "400 m" : "¼ mile")."
        case .tooLong: "This route is too long to publish. Make two of it."
        case .name:
            "This name can’t be published. Use letters, numbers and punctuation, without emoji and without a link. You can rename the route on its page."
        }
    }
}

extension OfferedRoutes.State {
    /// On a line that leads to its page.
    var short: String {
        switch self {
        case .sending: "Not sent yet"
        case .waiting: "Waiting"
        case .published: "Published"
        case .refused: "Not used"
        case .notTaken(.leaving): "Not published"
        case .notTaken: "Not taken"
        case .takingBack: "Taking it back"
        }
    }

    /// Why a person at TrailGood, or the service, didn't take it. Nil when neither has said no.
    var why: String? {
        switch self {
        case .refused(let reason):
            switch reason {
            case "name": "Its name can’t be used. Give it another one, and publish it again."
            case "trails": "A part of it isn’t on a trail we know."
            case "closed": "A part of it is closed."
            case "private": "A part of it may be on private land."
            case "double": "There is one like it already."
            default: "It can’t be used."
            }
        case .notTaken(let trouble):
            switch trouble {
            case .tooMany: "You have 20 routes there already. Take one back, and then publish this one."
            case .blocked: "We don’t take routes from your account any more."
            case .leaving:
                "It isn’t published. It was still waiting when you asked to delete your account, so we didn’t send it. To publish it after all, tap “Publish”."
            case .other: "Our server didn’t take it. Get the newest TrailGood from the App Store, and then try again."
            }
        default: nil
        }
    }
}

extension RouteBoxProblem {
    /// After a tap that couldn't be carried out.
    var words: String {
        switch self {
        case .noConnection: "There’s no connection right now. Try again when you have one."
        case .signIn: "The sign-in didn’t work. Try it again."
        case .blocked: "We don’t take routes from your account any more."
        case .stopped: "That stopped when your hike began. Try it again after the hike."
        case .notNow, .tooMany, .refused: "Our server can’t do that right now. Try again later."
        }
    }
}

enum PublishWords {
    /// Nil when the hiker has just closed Apple's sheet.
    static func problem(_ error: any Error) -> String? {
        switch error {
        case SignInTrouble.cancelled: nil
        case SignInTrouble.failed: "The sign-in with Apple didn’t work. Try again later."
        case let problem as RouteBoxProblem: problem.words
        case let another as HikerRoutes.AnotherAccount: another.errorDescription
        default: "That didn’t work. \(error.localizedDescription)"
        }
    }

    /// Of a route that was published with another Apple Account.
    static func ofAnother(_ state: OfferedRoutes.State) -> String {
        state == .takingBack
            ? "It may still be there until you sign in with the Apple Account you published it with."
            : "You published it with another Apple Account, so we can’t tell how it stands."
    }

    /// Of a route from before TrailGood kept with which Apple Account it was published.
    static let ofUnknown = "To see how it stands, sign in with the Apple Account you published it with."

    /// After a deletion without an answer. Nobody knows more than that.
    static let unfinished =
        "Deleting your account didn’t finish, so we don’t know whether it’s gone. Delete it once more to be sure. It does no harm if it’s gone already."

    /// When the sign-in couldn't be ended at Apple.
    static let endAtApple =
        "Your account and everything you published with it are deleted, but we couldn’t tell Apple. To end the sign-in there too, open Settings on your iPhone, tap your name, and remove TrailGood under “Sign in with Apple”."
}
