import Foundation

/// A hike in a list, and how far away it is.
public struct Nearby: Sendable, Identifiable {
    public let hike: Hike
    /// In a straight line, m. Nil when the app doesn't know where the hiker is.
    public let away: Double?

    public init(hike: Hike, away: Double?) { (self.hike, self.away) = (hike, away) }

    public var id: Hike.ID { hike.id }
}

/// What the name of a hike on the map shows. While all are the same, the map needn't be drawn again.
public struct AreaPin: Sendable, Hashable {
    public let id: Hike.ID
    public let place: Coordinate
    public let isClosed: Bool
    public let isPartlyClosed: Bool

    /// Nil when nothing says where to put it.
    public init?(_ hike: Hike) {
        guard let place = hike.mark else { return nil }
        (id, self.place) = (hike.id, place)
        (isClosed, isPartlyClosed) = (hike.access.status == .closed, hike.access.status == .partlyClosed)
    }
}

extension Hike {
    /// The name without the signs in front, so that "(North) Park" is under N.
    fileprivate var nameInOrder: Substring { name.drop { !$0.isLetter && !$0.isNumber } }
}

extension [Hike] {
    /// The nearest first, or by name when the app doesn't know where the hiker is.
    public func sorted(from place: Coordinate?) -> [Nearby] {
        guard let place else {
            // From A to Z, so ".38 Special" and "7-11 Loop" come after that.
            let named = map { (hike: $0, name: String($0.nameInOrder)) }
            let (letters, others) = (
                named.filter { $0.name.first?.isLetter == true }, named.filter { $0.name.first?.isLetter != true }
            )
            return [letters, others].flatMap { hikes in
                hikes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
            .map { Nearby(hike: $0.hike, away: nil) }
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

    public private(set) var hikes: Hikes { didSet { version += 1 } }
    /// Changes whenever `hikes` does, which is quicker to compare.
    public private(set) var version = 0
    /// Where the hiker was for this order. Nil while it is by name.
    public private(set) var place: Coordinate?
    /// The number of the edition that `hikes` are from, with their closures. A newer one can be in use already, as long as they wait.
    public private(set) var edition: Int
    /// What is to be shown once it may. `isNew` when the hikes themselves are others, from newer data. `isShown` once only its order
    /// waits, and what it has no place for yet.
    private var next: (hikes: [Nearby], place: Coordinate?, edition: Int, isNew: Bool, isShown: Bool)?
    /// Something that was given to it isn't on the screen yet.
    public var isWaiting: Bool { next != nil }

    /// - Parameter hikes: Sorted from `place`.
    public init(_ hikes: [Nearby], from place: Coordinate?, of edition: Int) {
        (self.hikes, self.place, self.edition) = (Hikes(sorted: hikes), place, edition)
    }

    /// `hikes` are sorted from `place`, where the hiker is now.
    public mutating func offer(_ hikes: [Nearby], from place: Coordinate, of edition: Int, at moment: Moment) {
        next = (hikes, place, edition, next?.isNew ?? false, false)
        settle(at: moment)
    }

    /// The same list from newer data. What is known of each hike changes as soon as nothing moves, as a closure can't wait
    /// for the hiker to scroll up. Hikes that are new, and another order, wait for that.
    public mutating func renew(_ hikes: [Nearby], from place: Coordinate?, of edition: Int, at moment: Moment) {
        next = (hikes, place, edition, true, false)
        settle(at: moment)
    }

    /// To be called when the list comes to rest.
    public mutating func settle(at moment: Moment) {
        guard moment != .moving, let next else { return }
        let moved = place.flatMap { place in next.place.map { place.distance(to: $0) } }
        if moment == .atTop && (next.isNew || moved ?? .infinity > Self.step) || moved ?? 0 > Self.far {
            (hikes, place, edition, self.next) = (Hikes(sorted: next.hikes), next.place, next.edition, nil)
        } else if moved != nil || next.isNew, !next.isShown {
            hikes = hikes.renewed(from: next.hikes, saysHowFar: place != nil)
            edition = next.edition
            if !next.isNew, let moved, moved <= Self.step { self.next = nil } else { self.next?.isShown = true }
        }
    }
}

extension NearbyList {
    /// The hikes as they were sorted last, in the order that the list still has.
    ///
    /// There are thousands, and each is large. So a new place of the hiker copies none of them: the list has to be ready for the
    /// next frame.
    public struct Hikes: RandomAccessCollection, Sendable {
        private let sorted: [Nearby]
        /// Which one is where in the list. Nil when they are as they were sorted.
        private var order: [Int]?
        /// By name none says how far away it is.
        private var saysHowFar = true

        fileprivate init(sorted: [Nearby]) { self.sorted = sorted }

        public var startIndex: Int { 0 }
        public var endIndex: Int { order?.count ?? sorted.count }
        public subscript(index: Int) -> Nearby {
            let hike = sorted[order?[index] ?? index]
            return saysHowFar ? hike : Nearby(hike: hike.hike, away: nil)
        }

        /// The same in the same order, as `new` has them. What isn't there any more is gone.
        fileprivate func renewed(from new: [Nearby], saysHowFar: Bool) -> Hikes {
            var places: [Hike.ID: Int] = [:]
            places.reserveCapacity(new.count)
            for index in new.indices.reversed() { places[new[index].hike.id] = index }
            var hikes = Hikes(sorted: new)
            hikes.order = indices.compactMap { places[sorted[order?[$0] ?? $0].hike.id] }
            hikes.saysHowFar = saysHowFar
            return hikes
        }
    }
}
