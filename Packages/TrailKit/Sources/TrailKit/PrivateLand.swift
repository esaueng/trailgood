/// Where the trails around a route are on land that may be private. They belong to several hikes, and the data says it of
/// some of them only.
struct PrivateLand: Sendable, Hashable {
    /// The points of such trails, each with those next to it. A trail that only crosses one has a point with it in common,
    /// but no piece between two.
    private var next: [Coordinate: [Coordinate]] = [:]
    /// The points of the other trails.
    private var others: Set<Coordinate> = []

    init(_ trails: [[Coordinate]], others: [[Coordinate]]) {
        for (a, b) in trails.lazy.flatMap({ zip($0, $0.dropFirst()) }) where a != b {
            next[a, default: []].append(b)
            next[b, default: []].append(a)
        }
        self.others = Set(others.joined())
    }

    private func has(_ a: Coordinate, _ b: Coordinate) -> Bool {
        if isBeside(a, b) || isBeside(b, a) { return true }
        // Both can be between two points, as a route may begin and end or turn there. No trail has such a point, so this
        // is asked for few of them.
        guard next[a] == nil, next[b] == nil, !others.contains(a), !others.contains(b) else { return false }
        return next.contains { start, ends in
            ends.contains { Self.isOn(start, $0, a) && Self.isOn(start, $0, b) }
        }
    }

    /// Whether `place` is on a piece that begins at `point`.
    private func isBeside(_ point: Coordinate, _ place: Coordinate) -> Bool {
        next[point]?.contains { place == $0 || Self.isOn(point, $0, place) } ?? false
    }

    /// Whether `place` is on the straight piece from `a` to `b`.
    private static func isOn(_ a: Coordinate, _ b: Coordinate, _ place: Coordinate) -> Bool {
        a.distance(to: place) + place.distance(to: b) - a.distance(to: b) < 0.1
    }

    /// `line` has the points of the trails, but for its ends, which can be anywhere on them.
    func split(_ line: [Coordinate]) -> (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) {
        var parts: (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) = ([], [])
        var part: [Coordinate] = []
        var isPrivate = false
        func end() {
            guard part.count >= 2 else { return }
            if isPrivate { parts.mayBePrivate.append(part) } else { parts.rest.append(part) }
        }
        for (a, b) in zip(line, line.dropFirst()) {
            let isThis = has(a, b)
            if part.isEmpty || isThis != isPrivate {
                end()
                (part, isPrivate) = ([a], isThis)
            }
            part.append(b)
        }
        end()
        return parts
    }
}

extension Hike {
    /// Parts `lines`, which are on the trails of this hike or route, by whether the data says that the land may be private.
    /// Of the rest nobody may say that it is public.
    public func byLand(_ lines: [[Coordinate]]) -> (rest: [[Coordinate]], mayBePrivate: [[Coordinate]]) {
        guard let privateLand else { return mayBePrivate == nil ? (lines, []) : ([], lines) }
        let parts = lines.map(privateLand.split)
        return (parts.flatMap(\.rest), parts.flatMap(\.mayBePrivate))
    }
}
