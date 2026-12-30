import Foundation

/// A press of the Action button of an Apple Watch Ultra, and what it does now.
public enum ActionPress: Sendable, Hashable {
    /// watchOS sends the first one while it knows of no workout of ours, and the second one during a workout. It can be behind
    /// with that, so both look at the hike first.
    case startHike, wayBack

    public enum Hiking: Sendable, Hashable {
        case none
        /// What was saved is still on the screen.
        case saved
        /// - `offersWayBack`: The app has a button for it now.
        case underWay(isPaused: Bool, isGoingBack: Bool, offersWayBack: Bool)
    }

    /// Where the hiker stands.
    public struct Here: Sendable {
        /// The hikes that begin there. Empty as well when nobody knows where the hiker is.
        public var hikes: [Hike]
        /// How many of the hiker's own routes begin there.
        public var routes: Int
        /// The only one of them, on the closures of now. Nil when nobody can be led along it.
        public var route: Hike?
        /// There is something to read in the list before any hike starts.
        public var isListFirst: Bool

        public init(hikes: [Hike] = [], routes: Int = 0, route: Hike? = nil, isListFirst: Bool = false) {
            (self.hikes, self.routes, self.route, self.isListFirst) = (hikes, routes, route, isListFirst)
        }
    }

    public enum Answer: Sendable, Hashable {
        /// Find out where the hiker is, and ask again.
        case look
        /// With all that is asked and said before any hike.
        case start(Hike)
        /// The list, where the hiker picks one.
        case choose
        /// Lead the hiker back, and show the hike.
        case leadBack
        /// Only show the hike.
        case showHike
        /// Whatever is on the screen stays there.
        case stay

        /// For a log, so without the hike.
        public var name: String {
            switch self {
            case .look: "look"
            case .start: "start"
            case .choose: "choose"
            case .leadBack: "lead back"
            case .showHike: "show the hike"
            case .stay: "stay"
            }
        }
    }

    /// - Parameters:
    ///   - isBusy: Something is asked, or a hike is about to start. A press is no answer to that.
    ///   - here: Nil until somebody has looked.
    public func answer(_ hiking: Hiking, isBusy: Bool, here: Here?) -> Answer {
        if case .underWay(let isPaused, let isGoingBack, let offersWayBack) = hiking {
            // A break only ends when the hiker says so, and there is no way back during one.
            return !isPaused && !isGoingBack && offersWayBack ? .leadBack : .showHike
        }
        // Whoever wanted the way back doesn't want another hike.
        if isBusy || self == .wayBack { return .stay }
        guard let here else { return .look }
        // Never a guess. A trail of ours and a route of the hiker's own count alike.
        guard here.hikes.count + here.routes == 1, !here.isListFirst, let hike = here.hikes.first ?? here.route,
            here.route != nil || hike.access.status != .closed
        else { return .choose }
        return .start(hike)
    }
}
