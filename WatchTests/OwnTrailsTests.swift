import Foundation
import SwiftUI
import Testing
import TrailKit

@testable import TrailGoodWatch

/// The hiker's own routes and favorites from the iPhone. `OwnListTests` of TrailKit tries all that can go wrong with a file.
@MainActor
final class OwnTrailsTests {
    private typealias Route = TrailKit.Route

    private final class Link: PhoneLink {
        var isActive = true
        let isNear = true
        let onTheWay: Set<UUID> = []
        var said: [WatchWord] = []

        func send(_ file: URL, of hike: UUID) {}
        func takeBack(_ hike: UUID) {}
        func tell(_ message: [String: String]) {}
        func wake(at time: Date) {}
        func say(_ word: WatchWord) -> Bool {
            if isActive { said.append(word) }
            return isActive
        }
    }

    /// In what the iPhone sends one more trail is closed than in the app.
    private let published: TestEdition
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let link = Link()
    private let library: Library
    private let own: OwnListStore
    private let model: WatchModel

    init() throws {
        published = try TestEdition(
            daysOld: 0, daysOldInApp: 1, hilly: ["norway-ridge-pathway"], closedSince: ["cedar-run-nature-trail"])
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        library = .onWatch(root: root.appending(path: "Trails"), bundle: published.inApp, key: key)
        own = OwnListStore(root: root.appending(path: "Own"))
        model = WatchModel(root: root.appending(path: "Hikes"), library: library, own: own, link: link, wire: NoPhone())
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private var edition: Edition {
        get throws {
            guard case .ready(let edition) = model.state else { throw CancellationError() }
            return edition
        }
    }

    private func alongCedarRun(_ name: String = "Mine") async throws -> Route {
        let hike = try #require(await edition.hike("cedar-run-nature-trail"))
        return Route(name: name, savedAt: 1, line: hike.lines.max { $0.count < $1.count } ?? [])
    }

    /// As the system hands it over.
    private func come(_ list: OwnList, _ number: Int64) async throws {
        try own.keep(list, number: number)
        await model.takeTrails()
    }

    /// - Parameter isTaken: Else the system has only just handed them over.
    private func newerClosures(isTaken: Bool = true) async throws {
        final class Phone: WatchEnd {
            var folder: URL?
            var word: EditionWord?
            let aside = AsideWord([])
            var parcel: URL?
            func send(_ parcel: URL, of edition: Int) { self.parcel = parcel }
            func takeBack() {}
        }
        let phone = Phone()
        (phone.folder, phone.word) = (root.appending(path: "OnTheIPhone"), await library.word)
        try FileManager.default.createDirectory(at: #require(phone.folder), withIntermediateDirectories: true)
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        let there = Library.onWatch(root: root.appending(path: "Phone"), bundle: published.folder, key: key)
        await EditionSender(link: phone).offer(try await there.open(isHiking: false))
        try library.keep(parcel: #require(phone.parcel))
        if isTaken { await model.takeTrails() }
    }

    // MARK: The list

    @Test func theListComesAndTheIPhoneLearnsThatItDid() async throws {
        await model.open()
        #expect(model.own.list.isEmpty && link.said.last?.own?.message["number"] as? Int64 == 0)
        let route = try await alongCedarRun()
        let list = OwnList(routes: [route], favorites: [.route(route.id), .trail("norway-ridge-pathway")])
        try await come(list, 5)
        #expect(model.own.list == list)
        let word = try #require(link.said.last)
        let number = try edition.number
        #expect(word.own?.number == 5 && word.trails.edition == number)
        // Both in one context, as each replaces the last, and an older iPhone app still finds what it knows.
        #expect(EditionWord(word.context) == word.trails)
        #expect((word.context[HikeLink.own] as? [String: Any]).flatMap(OwnWord.init) == word.own)
        #expect(PropertyListSerialization.propertyList(word.context, isValidFor: .binary))
        // The app is opened anew, without the iPhone.
        let again = WatchModel(
            root: root.appending(path: "Hikes"), library: library, own: own, link: link, wire: NoPhone())
        await again.open()
        #expect(again.own.list == list)
        // And everything is taken away there.
        try await come(OwnList(), 6)
        #expect(model.own.list.isEmpty)
    }

    /// Such as when watchOS hands over two while the app opens.
    @Test func theNewestIsShownHoweverManyComeAtOnce() async throws {
        await model.open()
        let route = try await alongCedarRun()
        let reads = (1...Int64(12)).map { number in
            Task {
                var route = route
                route.name = "\(number)"
                try own.keep(OwnList(routes: [route]), number: number)
                await model.own.read()
            }
        }
        for read in reads { try await read.value }
        #expect(model.own.list.routes.map(\.name) == ["12"])
    }

    /// As the rows of a list do, of which one is on two pages and one leaves the screen right away.
    @Test func allRowsAreLookedAtTogether() async throws {
        await model.open()
        let route = try await alongCedarRun()
        var routes = (1...4).map { Route(name: "\($0)", savedAt: Double($0), line: route.line) }
        // This one is nowhere near a trail.
        routes[3].line = (0..<9).map { Coordinate(latitude: 43.5, longitude: -84.9 + Double($0) * 0.0004) }
        try await come(OwnList(routes: routes), 1)
        let edition = try edition
        let gone = Task { await model.own.look(at: routes[0], in: edition) }
        let rows = (routes + [routes[0]]).map { route in Task { await model.own.look(at: route, in: edition) } }
        gone.cancel()
        for row in rows { await row.value }
        for route in routes {
            let glance = try #require(model.own.glance(at: route, in: edition), "\(route.name)")
            let plan = await edition.plan(route)
            #expect(glance.notice.brief == NoticeText(plan).brief && glance.length == plan.route.length)
        }
    }

    @Test func aFileGoesWhereItBelongs() async throws {
        await model.open()
        let route = try await alongCedarRun()
        // One that lies where the system would put it.
        let other = OwnListStore(root: root.appending(path: "Other"))
        try other.keep(OwnList(routes: [route]), number: 3)
        let folder = other.root.appending(path: "new")
        let name = try #require(FileManager.default.contentsOfDirectory(atPath: folder.path).first)
        let file = folder.appending(path: name)
        // From a newer iPhone app, or without anything.
        #expect(!model.sender.keep(file, ["later": true]) && !model.sender.keep(file, nil))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(model.sender.keep(file, [HikeLink.own: true]))
        await model.takeTrails()
        #expect(model.own.list.routes == [route])
    }

    // MARK: The closures

    @Test func aRouteIsCheckedAgainstTheClosuresOnTheWatch() async throws {
        await model.open()
        let closed = try #require(await edition.hike("high-country-pathway")?.lines(.closed).first)
        let (open, shut) = (try await alongCedarRun(), Route(name: "Bridge", savedAt: 2, line: closed))
        try await come(OwnList(routes: [shut, open]), 1)
        for route in [open, shut] { await model.own.look(at: route, in: try edition) }
        let glance = try #require(model.own.glance(at: shut, in: edition))
        #expect(glance.notice.brief == "Closed part" && glance.away(from: closed[0]) == nil)
        let fine = try #require(model.own.glance(at: open, in: edition))
        #expect(fine.notice.brief == nil && fine.away(from: open.line[0]) == 0)
        // The texts of the watch: it can't change a route.
        let plan = await model.own.plan(shut, in: try edition)
        #expect(!plan.isReady && NoticeText(plan).text.contains("Change the route on your iPhone to go around it."))
        // The map shows where it is closed, and nothing to follow there.
        let ground = MapGround(plan)
        let size = CGSize(width: 150, height: 130)
        #expect(ground.walk.box.isNull && !ground.closed.box.isNull && size.width > 0)
        // Nobody is led along it, whoever asks.
        var forced = plan.hike
        forced.route = shut
        await model.begin(forced)
        #expect(model.session == nil && model.problem?.hasPrefix("This route can’t be walked now.") == true)
    }

    /// It was fine when the hiker looked at it.
    @Test func newerClosuresStopARoute() async throws {
        await model.open()
        let route = try await alongCedarRun()
        try await come(OwnList(routes: [route], favorites: [.route(route.id)]), 1)
        let seen = await model.own.plan(route, in: try edition)
        await model.own.look(at: route, in: try edition)
        let before = model.own.glance(at: route, in: try edition)
        #expect(seen.isReady && before != nil)
        try await newerClosures()
        // What the old ones said isn't shown any more, and the route stays in the list.
        let after = model.own.glance(at: route, in: try edition)
        #expect(after == nil && model.own.list.routes == [route])
        await model.begin(seen.hike)
        #expect(model.session == nil && model.problem?.hasPrefix("This route can’t be walked now.") == true)
        let plan = await model.own.plan(route, in: try edition)
        #expect(!plan.isReady && NoticeText(plan).brief == "Closed part")
    }

    /// The system has handed them over, and nobody has looked at them yet. During the hike they would wait.
    @Test(arguments: [true, false]) func closuresThatAreHereAlreadyCountForAHike(onARoute: Bool) async throws {
        await model.open()
        let route = try await alongCedarRun()
        try await come(OwnList(routes: [route]), 1)
        let seen =
            onARoute
            ? await model.own.plan(route, in: try edition).hike
            : try #require(try edition.outline("cedar-run-nature-trail"))
        let before = try edition.number
        try await newerClosures(isTaken: false)
        let still = try edition.number
        #expect(still == before)
        await model.begin(seen)
        let now = try edition.number
        #expect(now == before + 1 && model.session == nil && !model.sender.isHiking)
        let why = onARoute ? "This route can’t be walked now." : "The closures on this trail have just"
        #expect(model.problem?.hasPrefix(why) == true)
    }

    @Test func aRouteThatIsNotAsItWasSeenDoesNotStart() async throws {
        await model.open()
        let route = try await alongCedarRun()
        try await come(OwnList(routes: [route]), 1)
        var seen = await model.own.plan(route, in: try edition).hike
        seen.access.reasons = ["Something else"]
        await model.begin(seen)
        #expect(model.session == nil && model.problem?.contains("have just changed") == true)
        // Changed on the iPhone while its page was open.
        seen = await model.own.plan(route, in: try edition).hike
        var other = route
        other.line = Array(route.line.prefix(route.line.count / 2))
        try await come(OwnList(routes: [other]), 2)
        await model.begin(seen)
        #expect(model.session == nil && model.problem?.contains("have just changed") == true)
        // Deleted there.
        try await come(OwnList(), 3)
        await model.begin(seen)
        #expect(model.session == nil && model.problem == "This route isn’t on your iPhone any more.")
    }

    // MARK: The hike

    @Test func aRouteIsFollowedAndNothingChangesUnderTheHike() async throws {
        await model.open()
        let route = try await alongCedarRun()
        try await come(OwnList(routes: [route], favorites: [.route(route.id)]), 1)
        let plan = await model.own.plan(route, in: try edition)
        await model.begin(plan.hike)
        let session = try #require(model.session)
        #expect(session.hike.route == plan.route && session.recording.route?.id == route.id)
        #expect(session.recording.hikeName == "Mine" && model.problem == nil)
        // It is deleted on the iPhone meanwhile.
        let words = link.said.count
        try await come(OwnList(), 2)
        #expect(model.own.list.routes == [route] && link.said.count == words && model.session === session)
        #expect(session.hike.route == plan.route)
        model.discard()
        for _ in 0..<100 where link.said.count == words { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.own.list.isEmpty && link.said.last?.own?.number == 2)
    }

    /// A way of the hiker's own that is on no trail is led along too, with the doubt about it said first.
    @Test func theHikersOwnWayWorksToo() async throws {
        await model.open()
        // In a field, far from any trail.
        let line = (0..<40).map { Coordinate(latitude: 43.5, longitude: -84.9 + Double($0) * 0.0002) }
        let way = Route(name: "Behind the barn", savedAt: 1, line: line, walkedOn: UUID())
        try await come(OwnList(routes: [way]), 1)
        #expect(model.own.list.routes[0].walkedOn == way.walkedOn)
        let plan = await model.own.plan(way, in: try edition)
        #expect(plan.isReady && plan.trailsLine == "Your own way", "\(NoticeText(plan).title)")
        // The same as on the iPhone, where the page says it.
        #expect(NoticeText(plan).title == "Closures unknown" && OwnWayText(plan) != nil)
        await model.begin(plan.hike)
        #expect(model.session?.hike.route?.id == way.id && model.problem == nil)
        model.discard()
    }

    /// The paper with the hike is lost, as on a watch that was full when it began.
    @Test func aRouteGoesOnAfterACrash() async throws {
        await model.open()
        let plan = await model.own.plan(try await alongCedarRun(), in: try edition)
        let store = HikeStore(root: root.appending(path: "Hikes"))
        let recording = HikeRecording(
            hike: plan.hike, startedAt: Date.now.timeIntervalSince1970 - 100, edition: try edition.number)
        try store.save(recording)
        let again = WatchModel(
            root: root.appending(path: "Hikes"), library: library, own: own, link: link, wire: NoPhone())
        await again.open()
        #expect(again.session?.id == recording.id && again.session?.hike.route == plan.route)
        again.discard()
    }

    /// As on the iPhone, the time counts how far it goes up.
    @Test func theClimbIsKnown() async throws {
        await model.open()
        try await newerClosures()
        let hike = try #require(await edition.hike("norway-ridge-pathway"))
        let line = try #require(hike.lines.max { $0.count < $1.count })
        let plan = await model.own.plan(Route(name: "Hills", savedAt: 1, line: line), in: try edition)
        // A short piece of it, in the hills that the test has made up.
        let climb = try #require(plan.climb)
        #expect(plan.isReady && climb.up + climb.down > 3 && plan.kindLine == "One way, hardly any climb")
    }
}
