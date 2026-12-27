import Foundation

public struct Coordinate: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// One hike from TrailGood Data. The README there says what each field means and what it does not.
public struct Hike: Sendable, Hashable, Identifiable {
    /// How far the data can be trusted. A label this app does not know counts as needing review.
    public enum Confidence: String, Sendable {
        case checked, sourcesAgree = "sources_agree", unverified, needsReview = "needs_review"
    }

    /// A shape this app does not know is treated as a network, which promises the least.
    public enum Shape: String, Sendable {
        case loop, nearLoop = "near_loop", lollipop, oneWay = "one_way", network, disconnected
    }

    public struct Access: Sendable, Hashable {
        /// A status this app does not know counts as closed.
        public enum Status: String, Sendable {
            case closed, partlyClosed = "partly_closed", rerouted, noClosureListed = "no_closure_listed", unknown
        }

        public var status: Status
        public var closedMiles: Double
        public var notes: [String]
        /// Managed seasons, such as "04/01-11/30".
        public var season: [String]
        /// When closures were last read. Which day that is depends on where the hiker is.
        public var asOf: Date?
        /// Every listed closure and reroute is in `sections`, on the hike's own lines. Without this any part of
        /// the trail may be closed.
        public var isPlaced = false
        /// Why, in the agency's words, such as "Temporarily Closed Due To Timber Harvest".
        public var reasons: [String] = []
    }

    /// A stretch of trail the agency lists as closed, or as the signed way around one.
    public struct Section: Sendable, Hashable {
        /// A kind this app does not know counts as closed.
        public enum Kind: String, Sendable { case closed, reroute }

        public var kind: Kind
        public var lines: [[Coordinate]]
    }

    public struct Parking: Sendable, Hashable {
        public var name: String?
        public var coordinate: Coordinate
    }

    public var id: String
    public var name: String
    public var place: String
    public var shape: Shape
    /// Every mile of trail once. For a network this is not the length of a hike.
    public var trailMiles: Double
    public var walkMiles: Double?
    /// How far apart the ends of a `nearLoop` are, m.
    public var endsApart: Double?
    public var circuitMiles: Double?
    public var climbFeet: Double?
    public var surface: String?
    public var access: Access
    public var parking: [Parking]
    public var sources: [String]
    public var confidence: Confidence
    public var issues: [String]
    public var lines: [[Coordinate]]
    public var sections: [Section] = []
    /// In the data's words. Nil when no source says.
    public var dogs: String?
    /// The way a hiker has chosen over these trails. Never in the data: `TrailNetwork.plan` makes such a hike.
    public var route: Route?

    /// Some of the trail is shut, but the pack cannot say exactly where.
    public var hasUnplacedClosure: Bool {
        switch access.status {
        case .partlyClosed: !access.isPlaced || lines(.closed).isEmpty
        case .closed, .rerouted: !access.isPlaced
        case .noClosureListed, .unknown: false
        }
    }

    /// Whether the app may lead anyone there. Not to a closed hike, and not where the start could be the closed part.
    public var givesDirections: Bool { access.status != .closed && !hasUnplacedClosure }

    public func lines(_ kind: Section.Kind) -> [[Coordinate]] {
        sections.filter { $0.kind == kind }.flatMap(\.lines)
    }
}

/// GeoJSON `MultiLineString`.
struct LineGeometry: Decodable {
    var type: String
    var coordinates: [[[Double]]]

    var lines: [[Coordinate]] {
        coordinates.map { line in
            line.compactMap { $0.count >= 2 ? Coordinate(latitude: $0[1], longitude: $0[0]) : nil }
        }.filter { $0.count >= 2 }
    }
}

/// `closures.geojson`.
struct SectionCollection: Decodable {
    var features: [Feature]

    struct Feature: Decodable {
        struct Properties: Decodable {
            var hike: String
            var kind: String
        }
        var properties: Properties
        var geometry: LineGeometry

        var section: Hike.Section {
            Hike.Section(kind: Hike.Section.Kind(rawValue: properties.kind) ?? .closed, lines: geometry.lines)
        }
    }
}

/// `hikes.geojson`.
struct HikeCollection: Decodable {
    var built: String
    var features: [Feature]

    struct Feature: Decodable {
        var properties: Properties
        var geometry: LineGeometry

        struct Properties: Decodable {
            struct Access: Decodable {
                var status: String
                var closed_miles: Double
                var notes: [String]
                var season: [String]?
                var as_of: String?
                var sections_placed: Bool?
                var reasons: [String]?
            }
            struct Parking: Decodable {
                var lon: Double
                var lat: Double
                var name: String?
            }
            var id: String
            var name: String
            var place: String
            var shape: String
            var trail_miles: Double
            var walk_miles: Double?
            var ends_apart_m: Double?
            var circuit_miles: Double?
            var climb_ft: Double?
            var surface: String?
            var access: Access
            var parking: [Parking]
            var dogs: String?
            var sources: [String]
            var confidence: String
            var issues: [String]
        }

        var hike: Hike {
            let p = properties
            return Hike(
                id: p.id, name: p.name, place: p.place, shape: Hike.Shape(rawValue: p.shape) ?? .network,
                trailMiles: p.trail_miles, walkMiles: p.walk_miles, endsApart: p.ends_apart_m,
                circuitMiles: p.circuit_miles,
                climbFeet: p.climb_ft, surface: p.surface,
                access: Hike.Access(
                    status: Hike.Access.Status(rawValue: p.access.status) ?? .closed,
                    closedMiles: p.access.closed_miles, notes: p.access.notes, season: p.access.season ?? [],
                    asOf: p.access.as_of.flatMap { try? Date($0, strategy: .iso8601) },
                    isPlaced: p.access.sections_placed ?? false, reasons: p.access.reasons ?? []),
                parking: p.parking.map {
                    Hike.Parking(name: $0.name, coordinate: Coordinate(latitude: $0.lat, longitude: $0.lon))
                },
                sources: p.sources, confidence: Hike.Confidence(rawValue: p.confidence) ?? .needsReview,
                issues: p.issues, lines: geometry.lines, dogs: p.dogs == "unknown" ? nil : p.dogs)
        }
    }
}
