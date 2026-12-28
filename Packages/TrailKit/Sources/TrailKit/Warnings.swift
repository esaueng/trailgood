/// Tells the hiker what the tracker noticed, once it is clear that it is so now. Places from while the app was closed
/// can come first, and by the time GPS has found the hiker they may be somewhere else, or still on a closed part.
public struct Warnings: Sendable {
    private var held: [HikeTracker.Event] = []

    public init() {}

    /// What to tell now. `events` are the new ones, and `tracker` has noticed them already.
    public mutating func toTell(_ events: [HikeTracker.Event], by tracker: HikeTracker) -> [HikeTracker.Event] {
        switch tracker.status {
        case .waitingForGPS:
            held += events.filter { !held.contains($0) }
            return []
        // Nobody knows either whether what is held still holds, so it is kept.
        case .gpsLost, .paused: return events
        case .notReached, .onTrail, .offTrail, .onClosed, .onOwnWay: break
        }
        // The tracker takes a few seconds to be sure that a hiker has left a closed part.
        let isUnclear = tracker.status == .onClosed && !tracker.isCloserPartClosed && !events.contains(.onClosed)
        let now = held.filter { !events.contains($0) && tracker.isSoNow($0) && !($0 == .onClosed && isUnclear) }
        held = isUnclear && held.contains(.onClosed) ? [.onClosed] : []
        return now + events
    }
}

extension HikeTracker {
    fileprivate func isSoNow(_ event: Event) -> Bool {
        switch event {
        case .onClosed: status == .onClosed
        case .nearClosed: closedNearby != nil && status != .onClosed
        case .offTrail: status == .offTrail
        case .reachedTrail, .backOnTrail: status == .onTrail
        case .backAtStart: isBackAtStart && !isPassingStart
        case .driving: isDriving
        case .gpsLost: status == .gpsLost
        case .gpsBack: status != .gpsLost
        case .offRoute: if case .off = onRoute { true } else { false }
        case .endOfRoute: isAtEnd
        }
    }
}
