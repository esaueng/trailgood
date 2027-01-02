import Testing

@testable import TrailKit

/// Trails that end at the start of each, from west to east.
private let hikes = [("west", "C", 0.0), ("middle", "A", 5000), ("east", "B", 10_000)].map { id, name, east in
    var hike = testHike([[at(east, 0), at(east + 100, 0)]])
    (hike.id, hike.name) = (id, name)
    return hike
}

private func list(from place: Coordinate?) -> NearbyList { NearbyList(hikes.sorted(from: place), from: place, of: 1) }

extension NearbyList {
    fileprivate var ids: [String] { hikes.map(\.id) }

    fileprivate mutating func go(to place: Coordinate, _ moment: Moment) {
        offer(TrailKitTests.hikes.sorted(from: place), from: place, of: 1, at: moment)
    }
}

@Test func theOrderGoesByTheFirstLetterAndNumbersComeAfterZ() {
    let names = [
        "7-11 Loop", "Zeeland Trail", ".38 Special", "Écorse River Trail", "(North) Park trails", "a loop",
        "“Old” Mill Trail", "1.21 Mile Loop", "Marsh Trail",
    ]
    let hikes = names.map { name in
        var hike = testHike([[at(0, 0), at(100, 0)]])
        hike.name = name
        return hike
    }
    let sorted = hikes.sorted(from: nil).map(\.hike.name)
    #expect(
        sorted == [
            "a loop", "Écorse River Trail", "Marsh Trail", "(North) Park trails", "“Old” Mill Trail", "Zeeland Trail",
            "1.21 Mile Loop", "7-11 Loop", ".38 Special",
        ])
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

/// The list comes to rest after every turn of the crown. As long as only the order waits, all else is on the screen already.
@Test func aListThatComesToRestAgainIsNotMadeAgain() {
    var list = list(from: at(2540, 0))
    list.go(to: at(3500, 0), .furtherDown)
    let version = list.version
    #expect(list.isWaiting && abs((list.hikes[1].away ?? 0) - 1500) < 1)
    for _ in 0..<3 {
        list.settle(at: .moving)
        list.settle(at: .furtherDown)
    }
    #expect(list.isWaiting && list.version == version)
    // The next place counts again.
    list.go(to: at(3600, 0), .furtherDown)
    #expect(list.version != version && abs((list.hikes[1].away ?? 0) - 1400) < 1)
    list.settle(at: .atTop)
    #expect(!list.isWaiting && list.ids == ["middle", "west", "east"])
}

@Test func aClosureFromNewerDataIsSeenAtOnce() {
    var newer = hikes
    newer[0].access.status = .closed
    let place = at(-100, 0)
    var list = list(from: place)
    list.renew(newer.sorted(from: place), from: place, of: 2, at: .moving)
    #expect(list.hikes[0].hike.access.status == .unknown)
    list.settle(at: .furtherDown)
    #expect(list.ids == ["west", "middle", "east"] && list.hikes[0].hike.access.status == .closed)
}

@Test func newHikesWaitForTheTopOfTheList() {
    var another = testHike([[at(1000, 0), at(1100, 0)]])
    (another.id, another.name) = ("another", "0")
    // One has gone from the data, which can't stay.
    let newer = [another] + hikes.dropLast()
    for place in [nil, at(-100, 0)] as [Coordinate?] {
        var list = list(from: place)
        list.renew(newer.sorted(from: place), from: place, of: 2, at: .furtherDown)
        #expect(list.ids == (place == nil ? ["middle", "west"] : ["west", "middle"]))
        // The hiker is found, or has walked a few steps, meanwhile.
        list.offer(newer.sorted(from: at(-90, 0)), from: at(-90, 0), of: 2, at: .furtherDown)
        #expect(list.hikes.count == 2 && list.hikes.allSatisfy { ($0.away == nil) == (place == nil) })
        list.settle(at: .atTop)
        #expect(list.ids == ["west", "another", "middle"])
    }
}

/// The map is drawn anew by this. Its hikes stay the same ones, and only later show what the newer edition says.
@Test func aPinChangesWhenItsTrailCloses() {
    let marked = hikes.map { hike in
        var hike = hike
        hike.mark = hike.lines[0][0]
        return hike
    }
    var newer = marked
    newer[0].access.status = .closed
    let place = at(-100, 0)
    var list = NearbyList(marked.sorted(from: place), from: place, of: 1)
    func pins() -> [AreaPin] { list.hikes.compactMap { AreaPin($0.hike) } }
    let before = pins()
    #expect(before.map(\.id) == ["west", "middle", "east"] && !before[0].isClosed)
    #expect(!list.isWaiting)
    list.renew(newer.sorted(from: place), from: place, of: 2, at: .moving)
    // What is on the screen is still the older one, and is called so.
    #expect(pins() == before && list.isWaiting && list.edition == 1)
    list.settle(at: .furtherDown)
    // Trails that are new wait until the list is at its top.
    #expect(list.isWaiting)
    #expect(pins() != before && pins()[0].isClosed && list.edition == 2)
    #expect(pins().map(\.id) == before.map(\.id))
    list.settle(at: .atTop)
    #expect(!list.isWaiting)
}
