import Foundation

/// How long a warning has the whole screen of the watch. It is the first thing the hiker sees of it, and some stay.
public struct LoudWarning<What: Hashable & Sendable>: Sendable, Hashable {
    public enum Look: Sendable, Hashable {
        case none
        /// All of the screen.
        case whole
        /// Everything else is back, with the color of the warning around it.
        case edge
    }

    /// So long it is looked at before the map comes back, s.
    public static var lasts: Double { 5 }

    /// What is wrong now. Nil when nothing is.
    public private(set) var what: What?
    /// It stays until the hiker has done something about it.
    public private(set) var stays = false
    /// Since when it has been looked at without a break.
    private var seenSince: Double?
    private var isDone = false

    public init() {}

    /// To be told of every change. Another warning begins from the start, and the same one doesn't, however its words change.
    ///
    /// - Parameters:
    ///   - isSeen: The screen is on, and the wrist is up. What nobody has seen for long enough begins again.
    public mutating func note(_ what: What?, stays: Bool, isSeen: Bool, at now: Double) {
        if what != self.what { (self.what, seenSince, isDone) = (what, nil, false) }
        self.stays = stays
        if what != nil, !isDone, isSeen {
            // A clock that was set back must not hold it.
            seenSince = min(seenSince ?? now, now)
        } else {
            if let seenSince, !stays, now - seenSince >= Self.lasts { isDone = true }
            seenSince = nil
        }
    }

    /// The hiker has read it.
    public mutating func settle() { if what != nil { isDone = true } }

    public func look(at now: Double) -> Look {
        guard what != nil else { return .none }
        if isDone { return .edge }
        guard !stays, let seenSince else { return .whole }
        return now - seenSince >= Self.lasts ? .edge : .whole
    }

    /// How long until `look` is another one by itself, s. Nil when it stays.
    public func rest(at now: Double) -> Double? {
        guard what != nil, !isDone, !stays, let seenSince else { return nil }
        return max(seenSince + Self.lasts - now, 0)
    }
}
