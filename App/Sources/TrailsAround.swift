import TrailKit

/// For which part of the map the trails are there to draw on, and which are on their way. A hiker who looks around goes on
/// drawing on those that are there.
struct TrailsAround {
    /// The trails that are read reach 20 miles, so this far from their middle, m, they are all there for a day's walk.
    private static let near = 8_000.0

    /// The middle of the trails that are there. Nil when they are those of a trail from the list.
    private(set) var middle: Coordinate?
    private var next: Coordinate?
    /// How often trails were asked for: only the last ones count.
    private(set) var asked = 0
    private(set) var isReading = false

    /// They are there for this place.
    func has(_ place: Coordinate) -> Bool { middle.map { $0.distance(to: place) <= Self.near } ?? false }
    /// They are on their way for it.
    func isGetting(_ place: Coordinate) -> Bool {
        isReading && next.map { $0.distance(to: place) <= Self.near } ?? false
    }

    static func isNear(_ distance: Double) -> Bool { distance <= near }

    /// - Parameter place: Nil for those of a trail from the list, or of a route to change.
    /// - Returns: What to give to `came`.
    mutating func ask(for place: Coordinate?) -> Int {
        asked += 1
        (next, isReading) = (place, true)
        return asked
    }

    /// Whether to use what has come. Not when others were asked for since, nor when something has been drawn meanwhile on
    /// those that are there: it would be gone.
    mutating func came(_ number: Int, isSomethingDrawn: Bool) -> Bool {
        guard number == asked else { return false }
        isReading = false
        guard !isSomethingDrawn else { return false }
        middle = next
        return true
    }

    /// Nothing is there any more, and what is on its way isn't wanted.
    mutating func forget() { (middle, next, isReading, asked) = (nil, nil, false, asked + 1) }
}
