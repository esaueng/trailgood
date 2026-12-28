/// Where the trails around a route are on land that may be private. They belong to several hikes, and the data says it of
/// some of them only.
struct PrivateLand: Sendable, Hashable {
    /// Points between the ends of such a trail. No other trail has them.
    private var inside: Set<Coordinate> = []
    /// From each end, where such trails go from there: others can end in the same place.
    private var ends: [Coordinate: [Coordinate]] = [:]

    init(_ trails: [[Coordinate]]) {
        for trail in trails where trail.count >= 2 {
            inside.formUnion(trail.dropFirst().dropLast())
            ends[trail[0], default: []].append(trail[1])
            ends[trail[trail.count - 1], default: []].append(trail[trail.count - 2])
        }
    }

    private func has(_ a: Coordinate, _ b: Coordinate) -> Bool {
        inside.contains(a) || inside.contains(b) || begins(a, b) || begins(b, a)
    }

    /// Whether `place` is on the first piece of such a trail from its end.
    private func begins(_ end: Coordinate, _ place: Coordinate) -> Bool {
        ends[end]?.contains { next in
            place == next || end.distance(to: place) + place.distance(to: next) - end.distance(to: next) < 0.1
        } ?? false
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
