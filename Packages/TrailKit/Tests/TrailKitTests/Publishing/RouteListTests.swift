import CryptoKit
import Foundation
import Testing

@testable import TrailKit

private let secret = Curve25519.Signing.PrivateKey()
private let routesKey = SigningKey(
    id: "routes-test", base64: secret.publicKey.rawRepresentation.base64EncodedString())!

/// An invented route along `places`.
func testRoute(_ name: String = "Evening loop", _ places: [Coordinate] = [at(0, 0), at(1000, 0)]) -> PublishedRoute {
    let line = RouteLine.encode(places)
    return PublishedRoute(
        id: PublishedRoute.newID(), name: name, length: Int(Route.length(of: places).rounded()), line: line)
}

/// The list as the service gives it.
func testList(
    _ routes: [PublishedRoute], key: String = routesKey.id, by secret: Curve25519.Signing.PrivateKey = secret,
    change: (inout [String: Any]) -> Void = { _ in }
) throws -> Data {
    let entries = try routes.map { route in
        var entry: [String: Any] = [
            "id": route.id, "name": route.name, "length": route.length, "line": route.line, "key": key,
            "ed25519": try secret.signature(for: route.message(key: key)).base64EncodedString(),
        ]
        change(&entry)
        return entry
    }
    return try JSONSerialization.data(withJSONObject: ["format": 1, "mark": "x", "routes": entries, "later": 1])
}

struct RouteListTests {
    private struct Example: Decodable {
        var publicKey: String
        var places: [[Double]]
        var goodNames, badNames: [String]
    }
    private let file = URL(filePath: #filePath).deletingLastPathComponent().appending(
        path: "../../../../../share/test/route-example.json")

    /// The service has the same file in its tests.
    @Test func theAppAndTheServiceUnderstandTheSame() throws {
        let data = try Data(contentsOf: file)
        let example = try JSONDecoder().decode(Example.self, from: data)
        let places = example.places.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        let all = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try JSONSerialization.data(withJSONObject: try #require(all["list"]))
        let key = try #require(SigningKey(id: "example", base64: example.publicKey))
        let route = try #require(try RouteList.read(list, keys: [key]).first)
        #expect(route.line == RouteLine.encode(places) && RouteLine.decode(route.line) == places)
        #expect(route.name == "Ünïcode’s “loop”, 2 mi + back" && route.route?.line == places)
        #expect(example.goodNames.filter { !PublishedRoute.isName($0) } == [])
        #expect(example.badNames.filter(PublishedRoute.isName) == [])
        #expect(try RouteList.read(list, keys: [routesKey]).isEmpty)
    }

    /// Nobody can put a route on this iPhone who doesn't have the key, and one key is never good for the other thing.
    @Test func onlySignedRoutesAreUsed() throws {
        let (good, other) = (testRoute(), testRoute("Another"))
        #expect(try RouteList.read(testList([good, other]), keys: [routesKey]) == [good, other])
        for (field, value) in [
            ("name", "Evil"), ("length", 1001), ("line", RouteLine.encode([at(0, 0), at(999, 0)])),
            ("id", PublishedRoute.newID()), ("key", "app-1"), ("ed25519", ""), ("ed25519", 7),
        ] as [(String, Any)] {
            let list = try testList([good, other]) { if $0["name"] as? String == "Another" { $0[field] = value } }
            #expect(try RouteList.read(list, keys: [routesKey]) == [good], "\(field)")
        }
        #expect(try RouteList.read(testList([good], by: Curve25519.Signing.PrivateKey()), keys: [routesKey]).isEmpty)
        // The same key under the name of the one for trails, and the other way round.
        #expect(try RouteList.read(testList([good], key: "app-1"), keys: [routesKey]).isEmpty)
        #expect(try RouteList.read(testList([good]), keys: SigningKey.builtIn).isEmpty)
        let routes = Set(SigningKey.forRoutes.map { $0.key.rawRepresentation })
        #expect(routes.isDisjoint(with: SigningKey.builtIn.map { $0.key.rawRepresentation }))
        #expect(throws: (any Error).self) {
            try AppIndex(signed: MadeUpEdition.make().index, keys: [routesKey])
        }
    }

    /// A signature that is good says nothing about whether the rest makes sense.
    @Test func leavesOutWhatMakesNoSense() throws {
        let good = testRoute()
        func broken(_ change: (PublishedRoute) -> PublishedRoute) -> PublishedRoute { change(testRoute()) }
        let bad = [
            broken { PublishedRoute(id: "../x", name: $0.name, length: $0.length, line: $0.line) },
            broken { PublishedRoute(id: $0.id, name: "a\nb", length: $0.length, line: $0.line) },
            broken { PublishedRoute(id: $0.id, name: "", length: $0.length, line: $0.line) },
            broken { PublishedRoute(id: $0.id, name: $0.name, length: $0.length, line: "") },
            broken { PublishedRoute(id: $0.id, name: $0.name, length: $0.length, line: "~~~~~~~~~~~") },
        ]
        #expect(try RouteList.read(testList(bad + [good, good]), keys: [routesKey]) == [good])
        for text in ["", "[]", "{}", #"{"format":2,"routes":[]}"#, #"{"format":1}"#] {
            #expect(throws: (any Error).self) { try RouteList.read(Data(text.utf8), keys: [routesKey]) }
        }
    }

    /// Whatever comes after as many as there may be isn't even decoded.
    @Test func looksAtNoMoreThanItUses() throws {
        let routes = (0..<10).map { testRoute("Route \($0)") }
        let decoder = JSONDecoder()
        decoder.userInfo[RouteList.atMost] = 3
        let file = try decoder.decode(RouteList.File.self, from: testList(routes))
        #expect(file.routes.compactMap(\.route) == Array(routes.prefix(3)))
        #expect(try JSONDecoder().decode(RouteList.File.self, from: testList(routes)).routes.count == 10)
    }

    @Test func linesComeBackAsTheyWere() {
        let line = [at(0, 0), at(300, -200), at(-5000, 7000), at(0, 0)]
        let rounded = RouteLine.rounded(line)
        #expect(RouteLine.decode(RouteLine.encode(line)) == rounded)
        #expect(zip(line, rounded).allSatisfy { $0.distance(to: $1) < 1 })
        #expect(RouteLine.rounded([at(0, 0), at(0.1, 0), at(50, 0)]).count == 2)
        for text in ["_", "_p~iF", " ", "é"] { #expect(RouteLine.decode(text) == nil, "\(text)") }
    }

    @Test func thinsALineAndKeepsItsDirection() {
        let wave = (0...1000).map { at(Double($0) * 10, 200 * sin(Double($0) / 20)) }
        for line in [wave, wave.reversed()] {
            let thin = RouteLine.thinned(line, 3)
            #expect(thin.count < 200 && thin.first == line.first && thin.last == line.last)
            #expect(line.allSatisfy { $0.distance(to: thin) <= 3.01 })
        }
        #expect(RouteLine.thinned([], 3).isEmpty && RouteLine.thinned([at(0, 0)], 3).count == 1)
        // There and back keeps its far end.
        #expect(
            RouteLine.thinned([at(0, 0), at(500, 0), at(1000, 0), at(0, 0)], 3) == [at(0, 0), at(1000, 0), at(0, 0)])
    }

    // MARK: On the iPhone

    private func shelf() throws -> RouteShelf {
        RouteShelf(folder: try temporaryFolder().appending(path: "Routes"), keys: [routesKey])
    }

    @Test func keepsTheListForADay() throws {
        let shelf = try shelf()
        #expect(shelf.routes().isEmpty && shelf.isOld())
        let (one, two) = (testRoute("One"), testRoute("Two"))
        try shelf.take(testList([one, two]))
        #expect(shelf.routes() == [one, two] && !shelf.isOld())
        #expect(shelf.isOld(at: .now + 86_500) && shelf.isOld(at: .now - 500))
        // Something else, such as the page of a hotel, doesn't take its place.
        #expect(throws: (any Error).self) { try shelf.take(Data("<html>".utf8)) }
        #expect(shelf.routes() == [one, two])
        // One that is taken back is missing from the next.
        try shelf.take(testList([two]))
        #expect(shelf.routes() == [two])
    }

    private func list(_ routes: [PublishedRoute], _ number: Any) throws -> Data {
        var all = try #require(try JSONSerialization.jsonObject(with: testList(routes)) as? [String: Any])
        all["number"] = number
        return try JSONSerialization.data(withJSONObject: all)
    }

    /// As from a cache. But nothing may keep a newer one out for long.
    @Test func anOlderListDoesNotTakeThePlaceOfANewerOne() throws {
        let shelf = try shelf()
        let (old, new) = (testRoute("Old"), testRoute("New"))
        let now = Date.now
        let number = Int(now.timeIntervalSince1970 * 1000)
        try shelf.take(list([new], number), at: now)
        #expect(shelf.routes() == [new])
        for older in [try list([old, new], number - 1), try testList([old, new]), try list([old], "x")] {
            try shelf.take(older, at: now + 90_000)
            #expect(shelf.routes() == [new])
            // It isn't asked for over and over.
            #expect(!shelf.isOld(at: now + 90_001))
        }
        try shelf.take(list([old, new], number), at: now)
        #expect(shelf.routes() == [old, new])
        // The storage was made anew. That is later, so its number is higher.
        try shelf.take(list([old], number + 1), at: now)
        #expect(shelf.routes() == [old])
        // The clock of the service was wrong by years. The next one that is right is taken all the same.
        try shelf.take(list([new], number * 2), at: now)
        #expect(shelf.routes() == [new])
        try shelf.take(list([old], number + 2), at: now)
        #expect(shelf.routes() == [old])
    }

    /// Nobody knows by then that it was the hiker's own.
    @Test func whatTheHikerHasTakenBackIsLeftOutUntilTheListHasItNoMore() throws {
        let shelf = try shelf()
        let (mine, other) = (testRoute("Mine"), testRoute("Other"))
        let number = Int(Date.now.timeIntervalSince1970 * 1000)
        try shelf.take(list([mine, other], number))
        try shelf.leaveOut([mine.id])
        #expect(shelf.routes() == [other] && shelf.leftOut == [mine.id])
        // One that was made before that, and an old one.
        try shelf.take(list([mine, other], number + 1))
        try shelf.take(list([other], number - 1))
        #expect(shelf.routes() == [other] && shelf.leftOut == [mine.id])
        // Then there is no need to remember it.
        try shelf.take(list([other], number + 2))
        #expect(shelf.routes() == [other] && shelf.leftOut.isEmpty)
    }

    @Test func aHiddenRouteStaysHidden() throws {
        let shelf = try shelf()
        let (one, two) = (testRoute("One"), testRoute("Two"))
        try shelf.take(testList([one, two]))
        try shelf.hide(one.id)
        try shelf.hide(one.id)
        #expect(shelf.routes() == [two])
        try shelf.take(testList([one, two]))
        #expect(shelf.routes() == [two])
    }

    @Test func aListThatIsDamagedOnTheIPhoneShowsNothingUnsigned() throws {
        let folder = try temporaryFolder()
        let shelf = RouteShelf(folder: folder, keys: [routesKey])
        try shelf.take(testList([testRoute("One")]))
        let file = folder.appending(path: "list.json")
        let text = try String(contentsOf: file, encoding: .utf8).replacing("One", with: "Two")
        try Data(text.utf8).write(to: file)
        #expect(shelf.routes().isEmpty)
    }

    // MARK: Which of them fit

    @Test func findsThoseAlongATrail() async {
        let trail = testHike([[at(0, 0), at(3000, 0)]])
        let all = testRoute("All", [at(0, 2), at(3000, -2)])
        let part = testRoute("Part", [at(2000, 0), at(2500, 0), at(2500, 3000)])
        let crosses = testRoute("Crosses", [at(1000, -2000), at(1000, 2000)])
        let beside = testRoute("Beside", [at(0, 40), at(3000, 40)])
        let far = testRoute("Far", [at(50_000, 0), at(53_000, 0)])
        let finder = RouteFinder([crosses, part, beside, all, far])
        #expect(await finder.along(trail).map(\.name) == ["All", "Part"])
        // Half of a short trail is enough.
        #expect(await finder.along(testHike([[at(2500, 1000), at(2500, 1200)]])).map(\.name) == ["Part"])
        #expect(await finder.along(testHike([])).isEmpty)
        #expect(await RouteFinder().along(trail).isEmpty)
        #expect(finder[part.id] == part && finder["x"] == nil)
    }

    @Test func findsThoseWithAWordAndTheNearestFirst() async {
        let finder = RouteFinder([
            testRoute("Lake loop", [at(9000, 0), at(9900, 0)]), testRoute("Dune loop", [at(100, 0), at(1000, 0)]),
            testRoute("Bluff", [at(4000, 0), at(5000, 0)]),
        ])
        #expect(await finder.find(from: nil).map(\.name) == ["Bluff", "Dune loop", "Lake loop"])
        #expect(await finder.find(from: at(4400, 0)).map(\.name) == ["Bluff", "Dune loop", "Lake loop"])
        #expect(await finder.find("LOOP", from: at(9000, 0)).map(\.name) == ["Lake loop", "Dune loop"])
        #expect(await finder.find("x", from: nil).isEmpty)
    }

    /// As many as there may ever be, for the whole of Michigan.
    @Test func isQuickWithThousands() async throws {
        let routes = (0..<3000).map { number in
            let (east, north) = (Double(number % 60) * 5000 - 150_000, Double(number / 60) * 5000 - 100_000)
            return testRoute(
                "Route \(number)", (0...120).map { at(east + Double($0) * 60, north + Double($0 % 7) * 30) })
        }
        let shelf = try shelf()
        try shelf.take(testList(routes))
        let clock = ContinuousClock()
        var finder = RouteFinder()
        let open = clock.measure { finder = RouteFinder(shelf.routes()) }
        #expect(finder.all.count == 3000)
        let trail = testHike([routes[1500].route!.line])
        let along = await clock.measure { #expect(await finder.along(trail).contains(routes[1500])) }
        // Far more than it takes, as other tests run at the same time.
        #expect(open < .seconds(20) && along < .seconds(5), "\(open), \(along)")
        print("3000 routes: open \(open), along \(along)")
    }
}
