import Foundation

/// A hike in a list, and how far away it is.
public struct Nearby: Sendable, Identifiable {
    public let hike: Hike
    /// In a straight line, m. Nil when the app doesn't know where the hiker is.
    public let away: Double?

    public init(hike: Hike, away: Double?) { (self.hike, self.away) = (hike, away) }

    public var id: Hike.ID { hike.id }
}

extension [Hike] {
    /// The nearest first, or by name when the app doesn't know where the hiker is.
    public func sorted(from place: Coordinate?) -> [Nearby] {
        guard let place else {
            return sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map {
                Nearby(hike: $0, away: nil)
            }
        }
        return map { Nearby(hike: $0, away: $0.distance(from: place)) }.sorted { ($0.away ?? 0) < ($1.away ?? 0) }
    }
}

/// The hikes on a screen, in an order that doesn't change under the hiker's finger or eyes.
///
/// How far away each is follows the hiker at once, as long as nothing moves. The order follows only when they have gone
/// far enough for it to matter, and at a moment when nobody is reading further down.
public struct NearbyList: Sendable {
    /// What the hiker does with the list.
    public enum Moment: Sendable { case atTop, furtherDown, moving }

    /// Less than this, m, is no reason for another order.
    private static let step = 200.0
    /// Farther than this, m, the old order says little, so it changes wherever the list is.
    private static let far = 1609.344

    public private(set) var hikes: [Nearby]
    /// Where the hiker was for this order. Nil while it is by name.
    public private(set) var place: Coordinate?
    /// What is to be shown once it may.
    private var next: (hikes: [Nearby], place: Coordinate)?

    /// - Parameter hikes: Sorted from `place`.
    public init(_ hikes: [Nearby], from place: Coordinate?) { (self.hikes, self.place) = (hikes, place) }

    /// `hikes` are sorted from `place`, where the hiker is now.
    public mutating func offer(_ hikes: [Nearby], from place: Coordinate, at moment: Moment) {
        next = (hikes, place)
        settle(at: moment)
    }

    /// To be called when the list comes to rest.
    public mutating func settle(at moment: Moment) {
        guard moment != .moving, let next else { return }
        let moved = place?.distance(to: next.place)
        if moment == .atTop && moved ?? .infinity > Self.step || moved ?? 0 > Self.far {
            (hikes, place, self.next) = (next.hikes, next.place, nil)
        } else if let moved {
            let away = Dictionary(next.hikes.map { ($0.id, $0) }) { first, _ in first }
            hikes = hikes.map { away[$0.id] ?? $0 }
            if moved <= Self.step { self.next = nil }
        }
    }
}
