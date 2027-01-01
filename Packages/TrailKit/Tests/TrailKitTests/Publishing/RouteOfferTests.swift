import Foundation
import Testing

@testable import TrailKit

struct RouteOfferTests {
    private static func edition(_ change: (inout MadeUpEdition) -> Void = { _ in }) async throws -> Edition {
        let made = try MadeUpEdition.make {
            $0.lines = [
                "a": [at(0, 0), at(1000, 0), at(2000, 0)], "b": [at(2000, 0), at(3000, 0)],
                "c": [at(1000, 0), at(1000, 1500)],
            ]
            change(&$0)
        }
        return try await Phone(made).library().open(isHiking: false)
    }

    private func offer(
        _ places: [Coordinate], name: String = "Mine", on edition: Edition, walkedOn: HikeRecording.ID? = nil
    ) async -> RouteOffer {
        let route = Route(name: name, savedAt: 7, line: places, walkedOn: walkedOn)
        return await edition.offer(await edition.plan(route))
    }

    @Test func aGoodRouteIsOnlyANameALengthAndALine() async throws {
        let edition = try await Self.edition()
        let places = [at(0, 0), at(1000, 0), at(1000, 1200)]
        let offer = await offer(places, on: edition)
        #expect(offer.problem == nil)
        #expect(offer.route.name == "Mine" && abs(offer.route.length - 2200) < 10)
        // Only the places that it takes, the same way round.
        #expect(offer.places.count == 3 && RouteLine.decode(offer.route.line) == offer.places)
        #expect(try #require(offer.places.first).distance(to: places[0]) < 2)
        let json = try JSONEncoder().encode(offer.route)
        let fields = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(Set(fields.keys) == ["id", "name", "length", "line"])
        // Each time under another one.
        #expect(await self.offer(places, on: edition).route.id != offer.route.id)
    }

    /// What others get leads them along the same way on their own iPhones.
    @Test func othersGetTheSameWay() async throws {
        // With small bends that nobody needs for finding the way, as most trails have.
        let wave = (0...300).map { at(Double($0) * 10, 120 * sin(Double($0) / 9) + Double($0 % 2) * 2.5) }
        let edition = try await Self.edition { $0.lines["a"] = wave }
        let offer = await offer(Array(wave[20...280]), on: edition)
        #expect(offer.problem == nil && offer.places.count < 120)
        let theirs = await edition.plan(try #require(offer.route.route))
        #expect(theirs.isReady && theirs.along.map(\.id) == ["a"])
        // To the meter, so that nobody reads another number, in miles or in kilometers.
        #expect(Int(theirs.route.length.rounded()) == offer.route.length)
        // The line alone is shorter, and the service takes the length all the same.
        #expect(Route.length(of: offer.places) < theirs.route.length - 10)
        #expect(PublishedRoute.fits(offer.route.length, offer.places))
    }

    /// The same limits as in share/routes/route.js.
    @Test func theLengthHasToFitTheLine() {
        let line = [at(0, 0), at(1000, 0)]
        #expect([956, 1000, 1249].allSatisfy { PublishedRoute.fits($0, line) })
        #expect([954, 1251].allSatisfy { !PublishedRoute.fits($0, line) })
    }

    @Test func aClosedPartCannotBePublished() async throws {
        let edition = try await Self.edition { $0.closedParts = ["a": [[at(400, 0), at(600, 0)]]] }
        #expect(await offer([at(0, 0), at(1000, 0)], on: edition).problem == .closed)
        #expect(await offer([at(1000, 0), at(2000, 0)], on: edition).problem == nil)
        let all = try await Self.edition { $0.closed = ["a"] }
        #expect(await offer([at(0, 0), at(1000, 0)], on: all).problem == .closed)
    }

    @Test func norOneThatMayBePrivate() async throws {
        let edition = try await Self.edition { $0.land = ["a": "", "b": "no_public_owner_found"] }
        #expect(await offer([at(1000, 0), at(3000, 0)], on: edition).problem == .mayBePrivate)
        #expect(await offer([at(0, 0), at(1500, 0)], on: edition).problem == nil)
    }

    /// The hiker can follow it, as they have walked it. Others can't.
    @Test func norAWayOfOnesOwn() async throws {
        let edition = try await Self.edition()
        let shortcut = [at(0, 0), at(900, 0), at(1000, 400), at(1000, 1500)]
        let plan = await edition.plan(Route(name: "Mine", savedAt: 0, line: shortcut, walkedOn: UUID()))
        #expect(plan.isReady && !plan.own.isEmpty)
        #expect(await edition.offer(plan).problem == .offTrail)
        #expect(await offer(shortcut, on: edition).problem == .offTrail)
        #expect(await offer([at(0, 900), at(900, 900)], on: edition).problem == .offTrail)
    }

    @Test func norOneThatIsTooShortOrHasABadName() async throws {
        let edition = try await Self.edition()
        #expect(await offer([at(0, 0), at(300, 0)], on: edition).problem == .tooShort)
        let good = [at(0, 0), at(1000, 0)]
        #expect(await offer(good, name: "see example.com", on: edition).problem == .name)
        #expect(await offer(good, name: "😀", on: edition).problem == .name)
        #expect(await offer(good, name: "", on: edition).problem == .name)
        // Written in parts, as some keyboards do.
        let offer = await offer(good, name: "U\u{308}ber", on: edition)
        #expect(offer.problem == nil && Array(offer.route.name.unicodeScalars).count == 4)
    }

    @Test func norWhenTheTrailsCannotBeRead() async throws {
        let edition = try await Self.edition()
        let plan = RoutePlan(unread: Route(name: "Mine", savedAt: 0, line: [at(0, 0), at(1000, 0)]))
        #expect(await edition.offer(plan).problem == .unread)
    }
}
