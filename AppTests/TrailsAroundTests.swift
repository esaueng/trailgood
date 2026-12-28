import Testing
import TrailKit

/// Drawing goes on while the trails of another part of the map are read.
struct TrailsAroundTests {
    private let here = Coordinate(latitude: 45, longitude: -83.5)
    /// 11 km up the map.
    private let there = Coordinate(latitude: 45.1, longitude: -83.5)

    @Test func whatIsDrawnMeanwhileStays() {
        var trails = TrailsAround()
        let first = trails.ask(for: here)
        let isUsed = trails.came(first, isSomethingDrawn: false)
        #expect(isUsed)
        #expect(trails.has(here) && !trails.has(there))
        let next = trails.ask(for: there)
        // Until they have come, those that are there are still for the same place.
        #expect(trails.has(here) && !trails.has(there) && trails.isGetting(there) && !trails.isGetting(here))
        let isUsedToo = trails.came(next, isSomethingDrawn: true)
        #expect(!isUsedToo)
        #expect(trails.has(here) && !trails.has(there) && !trails.isGetting(there) && !trails.isReading)
    }

    @Test func onlyTheLastOnesCount() {
        var trails = TrailsAround()
        let first = trails.ask(for: here)
        let second = trails.ask(for: there)
        let isFirst = trails.came(first, isSomethingDrawn: false)
        #expect(!isFirst)
        #expect(trails.isReading)
        let isSecond = trails.came(second, isSomethingDrawn: false)
        #expect(isSecond)
        #expect(trails.has(there))
        let third = trails.ask(for: here)
        trails.forget()
        #expect(!trails.isReading && !trails.has(there))
        let isThird = trails.came(third, isSomethingDrawn: false)
        #expect(!isThird)
        // Of a trail from the list they have no middle.
        let listed = trails.ask(for: nil)
        let isListed = trails.came(listed, isSomethingDrawn: false)
        #expect(isListed)
        #expect(!trails.has(here))
    }
}
