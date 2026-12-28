import Foundation

/// The trails of all hikes in a pack as one network, to build routes over and to check them against the closures.
///
/// Nothing leads along a closed part, nor anywhere on a hike with a closure that can't be placed on the map.
public struct TrailNetwork: Sendable {
    /// This close to a route, m, trails and closures matter to whoever walks it.
    static let area = 1609.344
    /// A parking this close to a route, m, is one to walk it from.
    private static let parking = 400.0

    public let hikes: [Hike]
    let graph: TrailGraph
    let grid: SegmentGrid

    public init(hikes: [Hike]) {
        self.hikes = hikes
        graph = TrailGraph(
            owned: hikes.enumerated().flatMap { index, hike in hike.lines.map { (index, $0) } },
            closed: hikes.enumerated().flatMap { index, hike in
                (hike.access.status == .closed || hike.hasUnplacedClosure ? hike.lines : hike.lines(.closed))
                    .map { (index, $0) }
            })
        grid = SegmentGrid(graph)
    }

    /// The nearest place on any trail, for a map to look at.
    public func nearestTrail(to place: Coordinate) -> TrailGraph.Position? { graph.nearest(to: place) }

    /// All trails that can be walked, and those that can't.
    public var open: [[Coordinate]] { graph.edges.filter { !$0.isClosed }.map(\.points) }
    public var closed: [[Coordinate]] { graph.edges.filter(\.isClosed).map(\.points) }

    /// Why nobody is led along an edge.
    public enum Block: Sendable, Hashable {
        /// With the reasons the agency gives.
        case closed([String])
        /// A part of this hike is closed, and nobody can say which.
        case unplaced(hike: String)
    }

    func block(of edge: Int) -> Block? {
        let edge = graph.edges[edge]
        guard edge.isClosed else { return nil }
        let owners = edge.owners.map { hikes[$0] }
        if let hike = owners.first(where: \.hasUnplacedClosure) { return .unplaced(hike: hike.name) }
        var reasons: [String] = []
        for reason in owners.flatMap(\.access.reasons) where !reasons.contains(reason) { reasons.append(reason) }
        return .closed(reasons)
    }

    /// The hikes whose trails these are, the one with the longest part first.
    func hikes(along spans: [TrailGraph.Span]) -> [Hike] {
        var lengths: [Int: Double] = [:]
        for span in spans {
            for owner in graph.edges[span.edge].owners { lengths[owner, default: 0] += span.length }
        }
        return lengths.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { hikes[$0.key] }
    }

    /// Whether the data says of every hike on an edge that the land may be private. Where it doesn't of one of them, it has
    /// no such doubt about the trail.
    private func mayBePrivate(_ edge: TrailGraph.Edge) -> Bool {
        edge.owners.allSatisfy { hikes[$0].mayBePrivate != nil }
    }

    /// The parts of a way on land that may be private.
    func onPrivateLand(_ way: [TrailGraph.Span]) -> [[TrailGraph.Span]] {
        way.split { !mayBePrivate(graph.edges[$0.edge]) }.map(Array.init)
    }

    /// Fits a route to the trails and closures of this pack. `plan.route` then follows today's trails.
    public func plan(_ route: Route) -> RoutePlan {
        var plan = RoutePlan(route: route)
        let (pieces, blocked, crossed): ([[TrailGraph.Span]], [TrailGraph.Span], [Int])
        /// Of a route that can be walked.
        var line: [Coordinate]?
        if route.walkedOn != nil {
            let own = own(route.line)
            (pieces, blocked, crossed) = (own.pieces, own.blocked, own.crossed)
            (plan.closed, plan.own, plan.ends) = (own.closed, own.own, own.ends)
            line = own.line
        } else {
            let fit = fit(route.line)
            (pieces, blocked, crossed) = (fit.pieces, fit.blocked, fit.crossed)
            (plan.closed, plan.unknown, plan.ends) = (fit.closed, fit.unknown, fit.ends)
            line = pieces.first.map(graph.line)
        }
        plan.known = pieces.map(graph.line)
        plan.along = hikes(along: pieces.flatMap(\.self) + blocked)
        let land = pieces.flatMap(onPrivateLand)
        plan.onPrivateLand = land.map(graph.line)
        plan.mayBePrivate = hikes(along: land.flatMap(\.self))
        for block in blocked.compactMap({ block(of: $0.edge) }) + crossed.compactMap(block) {
            switch block {
            case .closed(let reasons): plan.reasons += reasons.filter { !plan.reasons.contains($0) }
            case .unplaced(let hike): if !plan.unplaced.contains(hike) { plan.unplaced.append(hike) }
            }
        }
        plan.longest = pieces.max { $0.reduce(0) { $0 + $1.length } < $1.reduce(0) { $0 + $1.length } } ?? []
        plan.first = pieces.first ?? []
        if plan.isReady, let line { plan.route.line = line }
        plan.hike = hike(for: plan)
        if plan.isReady {
            plan.climb = plan.hike.elevation(along: plan.route.line).map { Climb(up: $0.climb, down: $0.descent) }
        }
        return plan
    }

    /// The trails around a route as one hike, to show and to follow. It carries the route only when that can be walked.
    private func hike(for plan: RoutePlan) -> Hike {
        let line = plan.route.line
        let bounds = Bounds(line)
        let near = graph.edges.filter { bounds.meets(Bounds($0.points), margin: Self.area) }
        let owners = Set(near.flatMap(\.owners)).sorted().map { hikes[$0] }
        let closed = near.filter { edge in edge.isClosed && !edge.owners.contains { hikes[$0].hasUnplacedClosure } }
        let isUnplaced = owners.contains(where: \.hasUnplacedClosure)
        let main = plan.along.first
        let own = plan.isReady ? Self.once(plan.own) : []
        // Of a way that is on no trail nobody reports closures.
        let isUnknown = !own.isEmpty || plan.along.contains { $0.access.asOf == nil }
        let status: Hike.Access.Status =
            isUnplaced || !closed.isEmpty ? .partlyClosed : isUnknown ? .unknown : .noClosureListed
        var hike = Hike(
            // Of the hike it uses most, so that a hike along it is still found among those of the pack.
            id: main?.id ?? "", name: plan.route.name, place: main?.place ?? "",
            shape: .network, trailMiles: near.reduce(0) { $0 + $1.length } / 1609.344,
            access: Hike.Access(
                status: status, closedMiles: closed.reduce(0) { $0 + $1.length } / 1609.344, notes: [], season: [],
                // Of those with a source: that nobody reports closures for one trail doesn't make the others' newer.
                asOf: plan.along.compactMap(\.access.asOf).min(), isPlaced: !isUnplaced,
                reasons: plan.reasons),
            parking: [], sources: [], confidence: main?.confidence ?? .needsReview, issues: [],
            lines: near.map(\.points) + own,
            sections: closed.isEmpty ? [] : [Hike.Section(kind: .closed, lines: closed.map(\.points))])
        for parking in owners.flatMap(\.parking)
        where parking.coordinate.distance(to: line) <= Self.parking && !hike.parking.contains(parking) {
            hike.parking.append(parking)
        }
        if plan.isReady { (hike.route, hike.ownStretches) = (plan.route, own) }
        hike.privateLand = PrivateLand(
            near.filter(mayBePrivate).map(\.points) + own, others: near.filter { !mayBePrivate($0) }.map(\.points))
        hike.mayBePrivate = plan.mayBePrivate.first?.mayBePrivate
        hike.region = main?.region
        hike.heights = TrailHeights(of: owners)
        return hike
    }
}

/// A route as today's pack sees it.
public struct RoutePlan: Sendable, Identifiable {
    public internal(set) var route: Route
    /// Parts that are listed as closed, or that belong to a hike with a closure nobody can place.
    public internal(set) var closed: [[Coordinate]] = []
    /// Parts that are not on a trail we know.
    public internal(set) var unknown: [[Coordinate]] = []
    /// Short bits before and after the trails, such as from a car. They are left out.
    public internal(set) var ends: [[Coordinate]] = []
    /// The parts that can be walked, in order.
    public internal(set) var known: [[Coordinate]] = []
    /// Of a route from the hiker's own hike, the parts that are on no trail we know. They lead where the hiker walked then.
    public internal(set) var own: [[Coordinate]] = []
    /// Hikes with a part that is closed and can't be placed, which the route uses.
    public internal(set) var unplaced: [String] = []
    /// Why something on the route is closed, in the agency's words.
    public internal(set) var reasons: [String] = []
    /// The hikes whose trails it uses, the one it uses most first.
    public internal(set) var along: [Hike] = []
    /// Its parts on land that may be private, and the hikes there, the one with the longest part first.
    public internal(set) var onPrivateLand: [[Coordinate]] = []
    public internal(set) var mayBePrivate: [Hike] = []
    /// The trails around it can't be read, so nobody knows what is closed there.
    public private(set) var isUnread = false
    /// The trails around it.
    public internal(set) var hike: Hike
    /// What goes up and down along it. Nil when that isn't known for all of it, or it can't be walked.
    public internal(set) var climb: Climb?
    var longest: [TrailGraph.Span] = []
    var first: [TrailGraph.Span] = []

    public var id: Route.ID { route.id }

    init(route: Route) {
        self.route = route
        hike = Hike(
            id: "", name: route.name, place: "", shape: .network, trailMiles: 0,
            access: Hike.Access(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
            confidence: .needsReview, issues: [], lines: [])
    }

    /// A route whose trails can't be read. It still shows, but nobody is led along it.
    public init(unread route: Route) {
        self.init(route: route)
        (isUnread, unknown) = (true, [route.line])
    }

    /// The region that a route on no trail we know is in.
    public var region: Region.ID?
    /// The regions whose maps show it.
    public var regions: Set<Region.ID> {
        along.isEmpty ? Set([region].compactMap(\.self)) : Set(along.compactMap(\.region))
    }

    /// It follows trails we know, or the hiker's own steps, from end to end, and nothing on it is closed.
    public var isReady: Bool {
        closed.isEmpty && unknown.isEmpty && unplaced.isEmpty && (known.count == 1 || !own.isEmpty)
    }

    public mutating func name(_ name: String) {
        route.name = Route.clean(name)
        hike.name = route.name
        hike.route?.name = route.name
    }

    /// How much of it is not on a trail we know, m.
    public var unknownLength: Double { Self.length(unknown) }
    public var closedLength: Double { Self.length(closed) }
    public var endsLength: Double { Self.length(ends) }
    public var ownLength: Double { Self.length(own) }

    private static func length(_ lines: [[Coordinate]]) -> Double {
        lines.reduce(0) { $0 + Route.length(of: $1) }
    }
}

/// Which edges pass near a place, without looking at all of them.
struct SegmentGrid: Sendable {
    private struct Cell: Hashable { var x, y: Int32 }
    /// About 55 m high, and 40 m wide in Michigan.
    private static let size = 0.0005
    private var cells: [Cell: [Int32]] = [:]

    init(_ graph: TrailGraph) {
        for (index, edge) in graph.edges.enumerated() {
            for (a, b) in zip(edge.points, edge.points.dropFirst()) {
                let steps = Int(max(abs(a.latitude - b.latitude), abs(a.longitude - b.longitude)) / Self.size) + 1
                for step in 0...steps {
                    let share = Double(step) / Double(steps)
                    let cell = Self.cell(
                        a.latitude + share * (b.latitude - a.latitude),
                        a.longitude + share * (b.longitude - a.longitude))
                    if cells[cell]?.last != Int32(index) { cells[cell, default: []].append(Int32(index)) }
                }
            }
        }
    }

    private static func cell(_ latitude: Double, _ longitude: Double) -> Cell {
        Cell(x: Int32((longitude / size).rounded(.down)), y: Int32((latitude / size).rounded(.down)))
    }

    /// The edges that can be within 40 m of `place`, in order.
    func edges(near place: Coordinate) -> [Int] {
        let middle = Self.cell(place.latitude, place.longitude)
        // Two to the side, as cells get narrower to the north.
        var found: Set<Int32> = []
        for x in middle.x - 2...middle.x + 2 {
            for y in middle.y - 1...middle.y + 1 { found.formUnion(cells[Cell(x: x, y: y)] ?? []) }
        }
        return found.map(Int.init).sorted()
    }
}
