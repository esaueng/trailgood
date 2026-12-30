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
///
/// It is only ever encoded as a part of `HandedHike`, which has what `CodingKeys` leaves out.
public struct Hike: Sendable, Hashable, Identifiable, Codable {
    /// How far the data can be trusted. A label this app does not know counts as needing review.
    public enum Confidence: String, Sendable, Codable {
        case checked, sourcesAgree = "sources_agree", unverified, needsReview = "needs_review"
    }

    /// A shape this app does not know is treated as a network, which promises the least.
    public enum Shape: String, Sendable, Codable {
        case loop, nearLoop = "near_loop", lollipop, oneWay = "one_way", network, disconnected
    }

    public struct Access: Sendable, Hashable, Codable {
        /// A status this app does not know counts as closed.
        public enum Status: String, Sendable, Codable {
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

        /// Of a hike that the data says nothing about.
        static let unknown = Access(status: .unknown, closedMiles: 0, notes: [], season: [])

        /// Who tells of closures. A note of anyone but the DNR begins with their name.
        public enum Agency: String, Sendable, CaseIterable {
            case dnr = "Michigan DNR", parks = "National Park Service", wildlife = "U.S. Fish and Wildlife Service"

            var prefix: String { "\(rawValue): " }
        }

        /// What `agency` says, in its own words, without a note that is only a part of another.
        public func notes(of agency: Agency) -> [String] {
            let own = notes.filter { Self.author(of: $0) == agency }
            return own.enumerated().filter { i, note in
                !own.enumerated().contains { j, other in i != j && other.contains(note) && (other != note || j < i) }
            }
            .map { $1.hasPrefix(agency.prefix) ? String($1.dropFirst(agency.prefix.count)) : $1 }
        }

        private static func author(of note: String) -> Agency {
            Agency.allCases.first { note.hasPrefix($0.prefix) } ?? .dnr
        }

        /// Whose closures `asOf` is about. Both when the data leaves open which of them it was.
        public var readFrom: [Agency] {
            guard asOf != nil else { return [] }
            guard !notes(of: .parks).isEmpty else { return [.dnr] }
            // The DNR has something to say wherever a status is known, unless the park alone closed it. Only the park gives
            // that reason. Both can say just "Closed", and then the note may be about something else, such as a road.
            let isClosedByPark = !reasons.isEmpty && reasons.allSatisfy { $0 == "Park Closure" }
            return status == .unknown || isClosedByPark && notes(of: .dnr).isEmpty ? [.parks] : [.dnr, .parks]
        }
    }

    /// A stretch of trail the agency lists as closed, or as the signed way around one.
    public struct Section: Sendable, Hashable, Codable {
        /// A kind this app does not know counts as closed.
        public enum Kind: String, Sendable, Codable { case closed, reroute }

        public var kind: Kind
        public var lines: [[Coordinate]]
    }

    public struct Parking: Sendable, Hashable, Codable {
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
    /// Of the same way back, for `oneWay`. Nil when the data doesn't say.
    public var climbBackFeet: Double?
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
    /// Why the land may be private, in the data's words. Nil doesn't say that it is public.
    public var mayBePrivate: String?
    /// Which of the trails around a route that is about. Without it, it is about all of the hike. Never in the data.
    var privateLand: PrivateLand?
    /// The way a hiker has chosen over these trails. Never in the data: `TrailNetwork.plan` makes such a hike.
    public var route: Route?
    /// The parts of `route` on no trail we know, where the hiker has walked before. They are among `lines` too, so that the
    /// hiker is found on them and led back over them. Never in the data.
    public internal(set) var ownStretches: [[Coordinate]] = []
    /// Whose map shows it.
    public var region: Region.ID?
    /// Only what a list and the map of the state need: its line is drawn roughly, and parking and sources are left out.
    /// Nobody can be led along it. `Edition.hike` has all of it.
    public var isOutline = false
    /// Where to mark an outline on a map: on the trail, nearest to where one parks if that is known. It isn't the start,
    /// and nobody is sent there.
    public var mark: Coordinate?
    /// Of `lines`, or of the trails that `route` follows. Nil when they are not known. Ask `elevation` and `relief`.
    public var heights: TrailHeights?

    private enum CodingKeys: String, CodingKey {
        case id, name, place, shape, trailMiles, walkMiles, endsApart, circuitMiles, climbFeet, climbBackFeet, surface,
            access
        case parking, sources, confidence, issues, lines, sections, dogs, mayBePrivate, route, ownStretches, region,
            isOutline
        case mark
    }

    /// Some of the trail is shut, but the pack cannot say exactly where.
    public var hasUnplacedClosure: Bool {
        switch access.status {
        case .partlyClosed: !access.isPlaced || lines(.closed).isEmpty
        case .closed, .rerouted: !access.isPlaced
        case .noClosureListed, .unknown: false
        }
    }

    /// Nobody is led anywhere on it: it is closed, or a part of it is and nobody can say which. Known of an outline too.
    public var isShut: Bool { access.status == .closed || hasUnplacedClosure }

    /// Whether the app may lead anyone there. Not to a closed hike, and not where the start could be the closed part.
    public var givesDirections: Bool { !isShut && !isOutline }

    /// Whether the same is listed as closed here as on `other`, whenever that was read.
    public func hasSameClosures(as other: Hike) -> Bool {
        func same(_ access: Access) -> Access {
            var access = access
            access.asOf = nil
            return access
        }
        return same(access) == same(other.access) && Set(sections) == Set(other.sections)
    }

    /// The id of a hike without a trail, such as one that was just begun wherever the hiker was.
    public static let ownWay = "own-way"
    public var hasNoTrail: Bool { id == Self.ownWay }

    /// A hike without a trail. It has a name to find it by, and nothing that anyone could be led along.
    public static func withoutTrail(named name: String) -> Hike {
        Hike(
            id: ownWay, name: name, place: "", shape: .network, trailMiles: 0,
            access: Access(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
            confidence: .unverified, issues: [], lines: [])
    }

    public func lines(_ kind: Section.Kind) -> [[Coordinate]] {
        sections.filter { $0.kind == kind }.flatMap(\.lines)
    }
}

/// GeoJSON `MultiLineString`, or a `LineString` as one line: some agencies draw a closure that way.
struct LineGeometry: Decodable {
    var coordinates: [[[Double]]]

    init(coordinates: [[[Double]]]) { self.coordinates = coordinates }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        coordinates =
            try values.decode(String.self, forKey: .type) == "LineString"
            ? [values.decode([[Double]].self, forKey: .coordinates)]
            : values.decode([[[Double]]].self, forKey: .coordinates)
    }

    private enum CodingKeys: String, CodingKey { case type, coordinates }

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

                var value: Hike.Access {
                    Hike.Access(
                        status: Hike.Access.Status(rawValue: status) ?? .closed, closedMiles: closed_miles,
                        notes: notes, season: season ?? [], asOf: as_of.flatMap { try? Date($0, strategy: .iso8601) },
                        isPlaced: sections_placed ?? false, reasons: reasons ?? [])
                }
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
            /// Files from before 2027 have none.
            var climb_back_ft: Double?
            var surface: String?
            /// Not in the files of a region: `closures-*.json.gz` has it.
            var access: Access?
            var parking: [Parking]
            var dogs: String?
            /// Files from before December 29, 2026 have none.
            var may_be_private: String?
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
                climbFeet: p.climb_ft, climbBackFeet: p.climb_back_ft, surface: p.surface,
                access: p.access?.value ?? .unknown,
                parking: p.parking.map {
                    Hike.Parking(name: $0.name, coordinate: Coordinate(latitude: $0.lat, longitude: $0.lon))
                },
                sources: p.sources, confidence: Hike.Confidence(rawValue: p.confidence) ?? .needsReview,
                issues: p.issues, lines: geometry.lines, dogs: p.dogs == "unknown" ? nil : p.dogs,
                mayBePrivate: p.may_be_private)
        }
    }
}
