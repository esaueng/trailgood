import Foundation
import Testing

@testable import TrailKit

struct SampleWalkTests {
    /// All along it looks like a hike on which all is well, with everything a hike screen can show.
    @Test func itIsAWalkToFollow() throws {
        var walk = try #require(SampleWalk())
        #expect(walk.hike.lines.count == 1 && walk.hike.name.isEmpty)
        #expect((3000...4000).contains(walk.profile.length) && walk.profile.climb > 20)
        #expect((0.3...0.45).contains(try #require(walk.line.here)))
        var here = 0.0
        var steps = 0
        while !walk.isOver {
            walk.walk(4)
            steps += 1
            guard case .onRoute(let place) = walk.guidance.now else {
                Issue.record("After \(steps) steps it says \(walk.guidance.now)")
                return
            }
            #expect(place.isClimbKnown && walk.guidance.caution == nil && !walk.guidance.hasClosedPart)
            #expect(walk.estimate != nil)
            let next = try #require(walk.line.here)
            #expect(next >= here - 0.001)
            here = next
        }
        // Long enough that nobody sees it begin again, and then there is still something ahead.
        #expect(steps > 300 && here < 0.95)
    }

    /// The hiker looks the way they walk, and doesn't turn on the spot.
    @Test func theHikerTurnsSlowly() throws {
        var walk = try #require(SampleWalk())
        var last = walk.facing
        while !walk.isOver {
            walk.walk(4)
            #expect(abs(TrailGraph.turn(from: last, to: walk.facing)) < 20)
            last = walk.facing
        }
    }
}
