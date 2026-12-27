import Foundation

/// A park, a forest or a county, with those of its trails that are in one region.
public struct TrailPlace: Sendable, Hashable, Identifiable {
    public let name: String
    /// From A to Z.
    public let hikes: [Hike]

    public var id: String { name }
}

extension Edition {
    /// The way to a trail without a map, a search or knowing where the hiker is: the places of each region, by name. Sorts
    /// every trail of the state, so off the main thread.
    @concurrent
    public func places() async -> [Region.ID: [TrailPlace]] {
        Dictionary(grouping: hikes) { $0.region ?? "" }.mapValues { hikes in
            Dictionary(grouping: hikes, by: \.place)
                .map { TrailPlace(name: $0, hikes: $1.sorted(from: nil).map(\.hike)) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}
