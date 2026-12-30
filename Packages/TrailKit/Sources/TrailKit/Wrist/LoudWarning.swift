import Foundation

/// How long a warning has the whole screen of the watch. It is the first thing the hiker sees of it, and some stay.
///
/// `Part` is something that a warning can say as well, such as that the way past here is closed. It is news too: when it comes
/// later, the warning has the whole screen again. At a border it can come and go with every fix, so once it was read it is only
/// news again after it was gone for a while, and that it is gone is no news at all.
public struct LoudWarning<What: Hashable & Sendable, Part: Hashable & Sendable>: Sendable, Hashable {
    public enum Look: Sendable, Hashable {
        case none
        /// All of the screen.
        case whole
        /// Everything else is back, with the color of the warning around it.
        case edge
    }

    /// So long it is looked at before the map comes back, s.
    public static var lasts: Double { 5 }
    /// A part that was gone for longer than this, s, is news again.
    public static var forgets: Double { 60 }

    /// What is wrong now. Nil when nothing is.
    public private(set) var what: What?
    /// What it says as well.
    public private(set) var part: Part?
    /// It stays until the hiker has done something about it.
    public private(set) var stays = false
    /// Since when it has been looked at without a break.
    private var seenSince: Double?
    private var isDone = false

    private struct Told: Sendable, Hashable {
        /// For how long it was on the whole screen, s.
        var seen = 0.0
        /// When it was last so.
        var at: Double
    }
    /// Of this warning, all that it has said as well.
    private var told: [Part: Told] = [:]
    /// Since when `seen` of the part that it says now hasn't been added up.
    private var addedAt: Double?

    public init() {}

    /// To be told of every change. Another warning begins from the start, and the same one doesn't, however its words change.
    ///
    /// - Parameters:
    ///   - isSeen: The screen is on, the wrist is up, and nothing is in front of it. What nobody has seen for long enough begins
    ///     again.
    public mutating func note(_ what: What?, adding part: Part? = nil, stays: Bool, isSeen: Bool, at now: Double) {
        if what != self.what {
            self = Self()
            self.what = what
        } else {
            add(until: now)
        }
        self.stays = stays
        if part != self.part {
            self.part = part
            if let part {
                var before = told[part] ?? Told(at: now)
                if now - before.at > Self.forgets { before.seen = 0 }
                before.at = now
                told[part] = before
                // It gets the time that it hasn't had yet, however long the rest was read.
                if before.seen < Self.lasts { (isDone, seenSince) = (false, now - before.seen) }
            }
        }
        if what != nil, !isDone, isSeen {
            // A clock that was set back must not hold it.
            seenSince = min(seenSince ?? now, now)
            addedAt = now
        } else {
            if !isDone, let part { told[part]?.seen = 0 }
            (seenSince, addedAt) = (nil, nil)
        }
    }

    private mutating func add(until now: Double) {
        if let seenSince, !stays, now - seenSince >= Self.lasts { isDone = true }
        guard let part else { return }
        if let addedAt { told[part]?.seen += max(now - addedAt, 0) }
        if isDone { told[part]?.seen = Self.lasts }
        told[part]?.at = now
    }

    /// The hiker has read it.
    public mutating func settle() {
        guard what != nil else { return }
        isDone = true
        if let part { told[part]?.seen = Self.lasts }
    }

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
