import Testing

@testable import TrailKit

/// Trails that end at the start of each, from west to east.
private let hikes = [("west", "C", 0.0), ("middle", "A", 5000), ("east", "B", 10_000)].map { id, name, east in
    var hike = testHike([[at(east, 0), at(east + 100, 0)]])
    (hike.id, hike.name) = (id, name)
    return hike
}

private func list(from place: Coordinate?) -> NearbyList { NearbyList(hikes.sorted(from: place), from: place) }

extension NearbyList {
    fileprivate var ids: [String] { hikes.map(\.id) }

    fileprivate mutating func go(to place: Coordinate, _ moment: Moment) {
        offer(TrailKitTests.hikes.sorted(from: place), from: place, at: moment)
    }
}

@Test func hikesAreByNameUntilTheHikerIsFound() {
    var list = list(from: nil)
    #expect(list.ids == ["middle", "east", "west"])
    #expect(list.hikes.allSatisfy { $0.away == nil })
    list.go(to: at(-100, 0), .atTop)
    #expect(list.ids == ["west", "middle", "east"])
    #expect(abs((list.hikes[0].away ?? 0) - 100) < 1)
}

@Test func theOrderWaitsWhileTheListMoves() {
    var list = list(from: nil)
    list.go(to: at(-100, 0), .moving)
    #expect(list.ids == ["middle", "east", "west"])
    #expect(list.place == nil)
    // Further down the hikes are not swapped either, and what stands above them stays true.
    list.settle(at: .furtherDown)
    #expect(list.ids == ["middle", "east", "west"])
    #expect(list.place == nil)
    list.settle(at: .atTop)
    #expect(list.ids == ["west", "middle", "east"])
    #expect(list.place != nil)
}

@Test func aFewStepsChangeTheDistancesButNotTheOrder() {
    // Halfway between two hikes, where a few steps make the other one the nearest.
    var list = list(from: at(2540, 0))
    #expect(list.ids == ["west", "middle", "east"])
    let before = list.hikes[1].away ?? 0
    list.go(to: at(2600, 0), .atTop)
    #expect(list.ids == ["west", "middle", "east"])
    #expect(abs(before - (list.hikes[1].away ?? 0) - 60) < 1)
    // Many of them add up.
    list.go(to: at(2800, 0), .atTop)
    #expect(list.ids == ["middle", "west", "east"])
}

@Test func furtherDownOnlyALongWayChangesTheOrder() {
    var list = list(from: at(2540, 0))
    list.go(to: at(3500, 0), .furtherDown)
    #expect(list.ids == ["west", "middle", "east"])
    #expect(abs((list.hikes[1].away ?? 0) - 1500) < 1)
    list.settle(at: .atTop)
    #expect(list.ids == ["middle", "west", "east"])
    list.go(to: at(9900, 0), .moving)
    #expect(list.ids == ["middle", "west", "east"])
    list.settle(at: .furtherDown)
    #expect(list.ids == ["east", "middle", "west"])
}
