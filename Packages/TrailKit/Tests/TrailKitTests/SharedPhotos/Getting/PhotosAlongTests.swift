import Foundation
import Testing

@testable import TrailKit

struct PhotosAlongTests {
    private func photos(_ places: [Coordinate]) throws -> [ListedPhoto] {
        try PhotoList.read(
            photoList(places.enumerated().map { photoEntry(photoID($0 + 1), at: [$1.latitude, $1.longitude]) }))
    }
    private func placed(_ hike: Hike, _ places: [Coordinate]) throws -> [(id: Int, feet: Int?)] {
        try hike.placed(photos(places)).map { (Int($0.id, radix: 16)!, $0.fromStart.map { Int($0.rounded()) }) }
    }

    @Test func alongOneLineWithoutAWalk() throws {
        let hike = testHike()
        let along = try placed(hike, [at(900, 3), at(100, 0), at(500, -4), at(500, 300)])
        // The last one isn't on this trail.
        #expect(along.map(\.id) == [2, 3, 1])
    }

    /// It is walked there and back, and each comes by the first time.
    @Test func thereAndBackCountsFromTheStart() throws {
        var hike = testHike([[at(0, 0), at(1609, 0)]])
        (hike.trailMiles, hike.walkMiles) = (1, 1)
        hike.parking = [.init(name: nil, coordinate: at(0, 10))]
        let course = try #require(hike.course)
        #expect(course.isClosed)
        let along = try placed(hike, [at(1600, 0), at(400, 5), at(800, 0)])
        #expect(along.map(\.id) == [2, 3, 1])
        for (one, distance) in zip(along, [400, 800, 1600]) { #expect(abs(try #require(one.feet) - distance) <= 3) }
    }

    /// The shorter way round.
    @Test func aLoopCountsBothWays() throws {
        var hike = testHike([[at(0, 0), at(400, 0), at(400, 400), at(0, 400), at(0, 0)]])
        hike.shape = .loop
        (hike.trailMiles, hike.walkMiles) = (1600 / 1609.344, 1600 / 1609.344)
        hike.parking = [.init(name: nil, coordinate: at(-5, 0))]
        _ = try #require(hike.course)
        let along = try placed(hike, [at(0, 200), at(400, 400), at(200, 0)])
        #expect(along.map(\.id) == [3, 2, 1] || along.map(\.id) == [1, 2, 3])
        let far = Dictionary(uniqueKeysWithValues: along.map { ($0.id, $0.feet ?? 0) })
        #expect(abs(far[1]! - 200) <= 3 && abs(far[2]! - 800) <= 3 && abs(far[3]! - 200) <= 3)
    }

    /// Nobody knows which way somebody goes in a trail system, or round a closed part.
    @Test func saysNoDistanceWhereThereAreWays() throws {
        var network = testHike([
            [at(0, 0), at(500, 0)], [at(500, 0), at(500, 500)], [at(500, 0), at(1000, 0)],
        ])
        network.shape = .network
        let along = try placed(network, [at(900, 0), at(100, 0), at(500, 300), at(500, 200)])
        #expect(along.map(\.id) == [2, 4, 3, 1] && along.allSatisfy { $0.feet == nil })
        var closed = testHike([[at(0, 0), at(1609, 0)]])
        (closed.trailMiles, closed.walkMiles) = (1, 1)
        closed.access.status = .partlyClosed
        #expect(try placed(closed, [at(1000, 0)]).map(\.feet) == [nil])
        network.isOutline = true
        #expect(try placed(network, [at(100, 0)]).isEmpty)
    }
}
