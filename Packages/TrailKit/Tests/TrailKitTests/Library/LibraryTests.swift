import CryptoKit
import Foundation
import Synchronization
import Testing
import WaterKit

@testable import TrailKit

struct AppIndexTests {
    @Test func aSignedIndexIsRead() throws {
        let edition = try MadeUpEdition.make { $0.number = 7 }
        let index = try AppIndex(signed: edition.index, keys: [MadeUpEdition.key])
        #expect(index.edition == 7)
        #expect(index.regions.map(\.id) == ["east", "west"])
        #expect(index.regions[0].area.contains(at(0, 0)))
        #expect(index.stateFiles.count == 6)
    }

    @Test func aWrongOrMissingSignatureIsRefused() throws {
        let edition = try MadeUpEdition.make()
        let other = Curve25519.Signing.PrivateKey()
        let object = try #require(try JSONSerialization.jsonObject(with: edition.index) as? [String: Any])
        let payload = try #require(Data(base64Encoded: object["payload"] as? String ?? ""))
        var changed = payload
        changed[changed.count / 2] ^= 1
        var tampered = object
        tampered["payload"] = changed.base64EncodedString()
        var unsigned = object
        unsigned["signatures"] = [[String: String]]()
        let wrong = [
            try MadeUpEdition.signed(payload, with: other),
            // By the right key under a name the app doesn't know.
            try MadeUpEdition.signed(payload, as: "other"),
            try JSONSerialization.data(withJSONObject: tampered), try JSONSerialization.data(withJSONObject: unsigned),
            payload, Data(), Data("<html>".utf8),
        ]
        for signed in wrong {
            #expect(throws: LibraryProblem.notSigned) { try AppIndex(signed: signed, keys: [MadeUpEdition.key]) }
        }
        #expect(throws: LibraryProblem.notSigned) { try AppIndex(signed: edition.index, keys: []) }
        #expect(throws: LibraryProblem.notSigned) { try AppIndex(signed: edition.index, keys: SigningKey.builtIn) }
    }

    /// While a key is replaced, an index has a signature with each.
    @Test func oneKnownSignatureIsEnough() throws {
        let edition = try MadeUpEdition.make()
        var object = try #require(try JSONSerialization.jsonObject(with: edition.index) as? [String: Any])
        let signature = try #require((object["signatures"] as? [[String: String]])?.first)
        object["signatures"] = [["key": "app-9", "ed25519": "AAAA"], signature]
        let signed = try JSONSerialization.data(withJSONObject: object)
        #expect(try AppIndex(signed: signed, keys: [MadeUpEdition.key]).edition == 1)
    }

    @Test func aNewFormatIsRefusedBeforeItIsRead() throws {
        let edition = try MadeUpEdition.make({ $0.format = 2 }) { $0["regions"] = "something new" }
        #expect(throws: LibraryProblem.newerFormat) { try AppIndex(signed: edition.index, keys: [MadeUpEdition.key]) }
    }

    /// Names become addresses and hashes become file names.
    @Test(arguments: ["../../hike.json", "a/b", "", ".hidden", "a..b", "https:x", "a b", "a?b", "a%2fb"])
    func aNameThatLeadsElsewhereIsRefused(name: String) throws {
        let edition = try MadeUpEdition.make({ _ in }) { payload in
            payload["overview"] = ["name": name, "bytes": 3, "sha256": String(repeating: "a", count: 64)]
        }
        #expect(throws: LibraryProblem.damaged(AppIndex.name)) {
            try AppIndex(signed: edition.index, keys: [MadeUpEdition.key])
        }
    }

    /// Runs in the release build too, where nothing but this list is ever used.
    @Test func theAppTrustsOnlyItsOwnKey() throws {
        #expect(SigningKey.builtIn.map(\.id) == ["app-1"])
        let raw = try #require(SigningKey.builtIn.first?.key.rawRepresentation)
        #expect(raw.base64EncodedString() == "pCXJISPteWHR2C21UO6kPI6c4T+IDZKquT/spApDmTI=")
    }
}

struct CatalogTests {
    /// The example of TrailGood Data.
    @Test func aLineIsReadLatitudeFirst() throws {
        let line = try #require(OutlineLine.line("_atqGnb~{Ng^n}@f^nK"))
        let want = [(45.0, -83.39), (45.005, -83.4), (45.0, -83.402)]
        #expect(line == want.map { Coordinate(latitude: $0.0, longitude: $0.1) })
        for damaged in ["_atqG", "_atqGnb~{", "\u{1}\u{2}", "~~~~~~~~~~~~~~"] {
            #expect(OutlineLine.line(damaged) == nil)
        }
    }

    @Test func aHikeInOutlineLeadsNobody() async throws {
        let phone = try Phone(try .make { $0.closed = ["b"] })
        let edition = try await phone.library().open(isHiking: false)
        #expect(edition.hikes.map(\.id) == ["a", "b", "c"])
        let outline = try #require(edition.hikes.first)
        #expect(outline.isOutline && outline.region == "east" && outline.lines[0].count == 3)
        #expect(outline.mark != nil && outline.start == nil && !outline.givesDirections && outline.course == nil)
        // But its length and its closures are the same as in full.
        #expect(outline.walk?.miles == 1.4)
        let full = try #require(try await edition.hike("a"))
        #expect(!full.isOutline && full.givesDirections && full.course != nil && full.start != nil)
        #expect(full.access == outline.access && full.region == "east")
        #expect(try await edition.hike("z") == nil)
    }

    @Test func whatTheClosureListLeavesOutIsUnknown() async throws {
        let phone = try Phone(try .make { $0.closed = ["b"] })
        let edition = try await phone.library().open(isHiking: false)
        #expect(edition.hikes.map(\.access.status) == [.noClosureListed, .closed, .unknown])
        #expect(edition.hikes[1].lines(.closed).count == 1 && edition.hikes[1].access.reasons == ["Flooded"])
        #expect(try await edition.hikes(in: "west")[0].access.status == .unknown)
        #expect(try await edition.hikes(in: "east")[1].access.status == .closed)
        await #expect(throws: LibraryProblem.noRegion) { try await edition.hikes(in: "south") }
    }

    @Test func aTrailGoesOnInTheNextRegion() async throws {
        for closed in [[], ["c"]] as [Set<String>] {
            let phone = try Phone(
                try .make {
                    $0.length = 2000
                    $0.closed = closed
                })
            let edition = try await phone.library().open(isHiking: false)
            let hike = try #require(try await edition.hike("b"))
            let network = try await edition.network(around: hike)
            #expect(network.hikes.map(\.id) == ["a", "b", "c"])
            var builder = RouteBuilder(network: network)
            #expect(builder.add(at(-3500, 150), within: 60) == nil)
            // Over the edge between the regions, unless the trail is closed there.
            let there = builder.add(at(-1500, 150), within: 60)
            #expect((there == nil) == closed.isEmpty)
            guard closed.isEmpty else { continue }
            let plan = network.plan(Route(name: "", savedAt: 0, line: builder.line))
            #expect(plan.isReady && plan.regions == ["east", "west"])
            #expect(plan.hike.region != nil && plan.hike.route != nil)
        }
        let edition = try await Phone(.make()).library().open(isHiking: false)
        let hike = try #require(try await edition.hike("a"))
        #expect(try await edition.network(around: hike, within: 1500).hikes.map(\.id) == ["a", "b"])
    }

    /// The outline of a hike can lie a little beside its trail. A closure on a trail that both share is still seen.
    @Test func aNeighbourIsFoundThoughItsOutlineIsBesideTheTrail() async throws {
        let edition = try await Phone(
            .make {
                $0.lines = ["a": [at(0, 0), at(1000, 0)], "c": [at(200, 0), at(800, 0)]]
                $0.outlines = ["c": [at(200, 9.5), at(800, 9.5)]]
                $0.closed = ["c"]
            }
        ).library().open(isHiking: false)
        let hike = try #require(try await edition.hike("a"))
        let network = try await edition.network(around: hike, within: 0)
        #expect(network.hikes.map(\.id).contains("c"))
        var builder = RouteBuilder(network: network)
        #expect(builder.add(at(500, 0), within: 60) == .closed(["Flooded"]))
        // Also when all that is known of the hike in the middle is its outline.
        let outline = try #require(edition.hikes.first { $0.id == "c" })
        #expect(try await edition.network(around: outline, within: 0).hikes.map(\.id).contains("a"))
    }

    @Test func anOutlineIsFoundByItsID() async throws {
        let edition = try await Phone(.make()).library().open(isHiking: false)
        #expect(edition.outline("b") == edition.hikes[1] && edition.outline("z") == nil)
    }

    /// Whatever its length, a route is judged as it would be with all trails of the state.
    @Test func aRouteIsPlannedWithTheTrailsAroundIt() async throws {
        let phone = try Phone(
            try .make {
                $0.hikes = ["east": ["a", "b", "d"], "west": ["c", "e"]]
                $0.lines = [
                    "a": [at(0, 0), at(2000, 0)], "b": [at(2000, 0), at(4000, 0)], "c": [at(4000, 0), at(6000, 0)],
                    // Far from the short route, and at the other end of the long one.
                    "d": [at(3000, 60_000), at(5000, 60_000)], "e": [at(70_000, 0), at(72_000, 0)],
                ]
                $0.closed = ["c"]
            })
        let edition = try await phone.library().open(isHiking: false)
        let whole = TrailNetwork(hikes: try await edition.hikes(in: "east") + edition.hikes(in: "west"))
        let routes = [
            ([at(500, 0), at(3500, 0)], ["a", "b", "c"]), ([at(500, 0), at(5000, 0)], ["a", "b", "c"]),
            ([at(1000, 0), at(4000, 60_000)], ["a", "b", "d", "c"]),
            // The way to it leads past none of the others, and only the corner of its box is near "e".
            ([at(3000, 60_000), at(3000, 0), at(71_000, 0)], ["a", "b", "d", "c", "e"]),
            ([at(5000, 60_000), at(70_000, 60_000)], ["d"]),
        ]
        for (line, near) in routes {
            let network = try await edition.network(along: line)
            #expect(Set(network.hikes.map(\.id)) == Set(near))
            let route = Route(name: "", savedAt: 0, line: line)
            let (plan, sure) = (network.plan(route), whole.plan(route))
            #expect(plan.isReady == sure.isReady && plan.regions == sure.regions && plan.hike == sure.hike)
        }
    }

    /// Some agencies draw a closure as one line and not as many.
    @Test func aPlainLineIsALineToo() throws {
        let text =
            #"{"features":[{"properties":{"hike":"a","kind":"new"},"geometry":{"type":"LineString","coordinates":[[-83,45],[-84,45]]}}]}"#
        let section = try #require(JSONDecoder().decode(SectionCollection.self, from: Data(text.utf8)).features.first)
        #expect(section.section.kind == .closed && section.section.lines.map(\.count) == [2])
    }

    @Test func closuresGetOld() throws {
        let read = try #require(Date(timestamp: "2026-12-27T16:39:31+00:00"))
        #expect(ClosureAge(read: read, now: read + 6 * 86_400) == .recent(read))
        #expect(ClosureAge(read: read, now: read + 8 * 86_400) == .old(read))
        // The phone's clock is wrong.
        #expect(ClosureAge(read: read, now: read - 3 * 86_400).isOld)
        #expect(ClosureAge(read: nil, now: read) == .unknown)
    }

    /// Not the day another source was read, which says nothing about closures.
    @Test func theEditionKnowsWhenItsClosuresWereRead() async throws {
        let edition = try await Phone(.make()).library().open(isHiking: false)
        #expect(edition.closuresRead == Date(timestamp: "2026-12-27T16:39:31Z"))
        #expect(edition.read.count == 2)
    }
}

@Suite(.timeLimit(.minutes(2))) struct LibraryTests {
    // MARK: Editions

    @Test func theEditionInTheAppIsThereWithoutAConnection() async throws {
        let phone = try Phone(.make())
        phone.server.set { $0.isOffline = true }
        let library = phone.library()
        let edition = try await library.open(isHiking: false)
        #expect(edition.number == 1 && edition.attribution == "© Everyone")
        #expect(try Data(contentsOf: #require(edition.overview)) == Data("coarse map".utf8))
        #expect(phone.files("files").isEmpty)
        await #expect(throws: LibraryProblem.noConnection) { try await library.update() }
        #expect(await library.regions().allSatisfy { $0.files == nil && $0.download == nil })
        let values = try phone.root.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func anUpdateGetsOnlyWhatChangedAndForTheWholeState() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        guard case .upToDate = try await library.update() else { return #expect(Bool(false)) }
        let next = try MadeUpEdition.make {
            $0.number = 2
            $0.closed = ["a"]
            // A newer map isn't fetched by itself.
            $0.maps["east"] = 2
        }
        phone.server.set { $0.edition = next }
        guard case .new(let edition) = try await library.update() else { return #expect(Bool(false)) }
        #expect(edition.number == 2 && edition.hikes[0].access.status == .closed)
        #expect(phone.server.asked() == [next.name("closures")])
        // Also after an update of the app, which takes the old files with it.
        try FileManager.default.removeItem(at: phone.bundle)
        #expect(try await phone.library().open(isHiking: false).hikes[0].access.status == .closed)
    }

    @Test func anOlderEditionIsRefused() async throws {
        let phone = try Phone(.make { $0.number = 5 })
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let old = try MadeUpEdition.make { $0.number = 4 }
        phone.server.set { $0.edition = old }
        await #expect(throws: LibraryProblem.older) { try await library.update() }
        #expect(await library.edition?.number == 5)
    }

    @Test func aNewerAppBringsItsNewerEdition() async throws {
        let phone = try Phone(.make())
        phone.server.set { $0.edition = try! .make { $0.number = 2 } }
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        _ = try await library.update()
        try FileManager.default.removeItem(at: phone.bundle)
        try MadeUpEdition.make { $0.number = 3 }.write(to: phone.bundle)
        #expect(try await phone.library().open(isHiking: true).number == 2)
        #expect(try await phone.library().open(isHiking: false).number == 3)
        #expect(phone.files("files").isEmpty)
    }

    /// For a moment, whenever a new edition is put on the server.
    @Test func aMissingIndexIsNoProblem() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.missing = [AppIndex.name] }
        guard case .notNow = try await library.update() else { return #expect(Bool(false)) }
    }

    enum Trouble: CaseIterable { case damaged, missing, brokenOff, unreadable, incomplete, twice }

    @Test(arguments: Trouble.allCases) func aFailedUpdateChangesNothing(trouble: Trouble) async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let good = try MadeUpEdition.make {
            $0.number = 2
            $0.closed = ["a"]
            $0.hikes["west"] = ["c", "d"]
        }
        let (closures, trails) = (good.name("closures"), good.name("trails-west"))
        phone.server.set { $0.edition = good }
        switch trouble {
        case .damaged: phone.server.set { $0.damaged = [closures: 2] }
        case .missing: phone.server.set { $0.missing = [trails] }
        case .brokenOff: phone.server.set { $0.piecesLeft = 1 }
        // Signed, but made wrongly.
        case .unreadable:
            phone.server.set { state in
                state.edition = try! .make({ $0.number = 2 }) { $0["closures"] = $0["overview"] }
            }
        case .incomplete:
            phone.server.set { state in
                state.edition = try! .make({
                    $0 = good
                    $0.files = [:]
                }) { payload in
                    var regions = payload["regions"] as! [[String: Any]]
                    regions[1]["trails"] = regions[0]["trails"]
                    payload["regions"] = regions
                }
            }
        case .twice:
            phone.server.set { state in
                state.edition = try! .make {
                    $0.number = 2
                    $0.hikes["west"] = ["a"]
                }
            }
        }
        await #expect(throws: LibraryProblem.self) { try await library.update() }
        for library in [library, phone.library()] {
            let edition = try await library.open(isHiking: false)
            #expect(edition.number == 1 && edition.hikes[0].access.status == .noClosureListed)
            try edition.check()
        }
        // Then it works, and what has come before isn't fetched again.
        _ = phone.server.asked()
        phone.server.set { state in
            (state.edition, state.missing, state.damaged, state.piecesLeft) = (good, [], [:], .max)
        }
        guard case .new(let edition) = try await library.update() else { return #expect(Bool(false)) }
        #expect(edition.hikes.map(\.id) == ["a", "b", "c", "d"])
        if trouble == .brokenOff { #expect(phone.server.asked().count == 2) }
        if trouble == .missing { #expect(phone.server.asked().contains(trails)) }
    }

    /// It can happen to a phone that runs out of power.
    @Test func aDamagedEditionGivesWayToTheOneInTheApp() async throws {
        let phone = try Phone(.make())
        let next = try MadeUpEdition.make {
            $0.number = 2
            $0.closed = ["a"]
        }
        phone.server.set { $0.edition = next }
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        _ = try await library.update()
        let index = try AppIndex(signed: next.index, keys: [MadeUpEdition.key])
        let url = try #require(phone.store.url(of: index.closures))
        try Data(count: index.closures.bytes).write(to: url)
        let again = phone.library()
        #expect(try await again.open(isHiking: false).number == 1)
        guard case .new(let edition) = try await again.update() else { return #expect(Bool(false)) }
        #expect(edition.number == 2 && edition.hikes[0].access.status == .closed)
    }

    // MARK: During a hike

    @Test func anUpdateWaitsUntilTheHikeHasEnded() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.closed = ["a"]
            }
        }
        guard case .waitsForHike = try await library.getUpdate() else { return #expect(Bool(false)) }
        #expect(await library.edition?.number == 1)
        // The app was closed in the middle of the hike and goes on with it.
        let again = phone.library()
        let edition = try await again.open(isHiking: true)
        #expect(edition.number == 1 && edition.hikes[0].access.status == .noClosureListed)
        #expect(await again.hikeEnded()?.number == 2)
        #expect(try await phone.library().open(isHiking: false).hikes[0].access.status == .closed)
    }

    /// Also when its trail isn't in the new edition at all.
    @Test func aHikeKeepsItsEditionWhenTheAppIsUpdated() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        let hike = try #require(try await library.open(isHiking: false).hike("a"))
        await library.hikeBegan(in: ["east"])
        try phone.updateApp {
            $0.number = 2
            $0.hikes["east"] = ["b"]
            $0.closed = ["b"]
        }
        // Closed and opened twice, as the first time could clean up what the second needs.
        for _ in 0..<2 {
            let edition = try await phone.library().open(isHiking: true)
            #expect(edition.number == 1)
            #expect(try await edition.hike("a") == hike)
            #expect(try Data(contentsOf: #require(edition.overview)) == Data("coarse map".utf8))
        }
        let again = phone.library()
        _ = try await again.open(isHiking: true)
        // What the app has brought is used as soon as the hike has ended.
        #expect(await again.hikeEnded()?.number == 2)
        #expect(try await phone.library().open(isHiking: false).number == 2)
        #expect(phone.files("files").isEmpty && phone.store.index(.edition) == nil)
    }

    @Test func theEditionKeptForAHikeIsRemovedAfterIt() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        #expect(phone.files("files").count == 6 && phone.store.index(.edition)?.edition == 1)
        await library.hikeEnded()
        #expect(try await phone.library().open(isHiking: false).number == 1)
        #expect(phone.files("files").isEmpty && phone.store.index(.edition) == nil)
    }

    @Test func aHikeBeginsWithoutRoomForItsEdition() async throws {
        var phone = try Phone(.make())
        phone.free = FreeSpace.keptForTrails
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        #expect(phone.files("files").isEmpty && phone.store.index(.edition) == nil)
        #expect(await library.edition?.number == 1)
        // The phone gets full in the middle of it.
        let full = Phone.fullDisk(after: 5)
        let other = try Phone(.make()).library(disk: full)
        _ = try await other.open(isHiking: false)
        await other.hikeBegan(in: ["east"])
        #expect(await other.edition?.number == 1)
    }

    /// A phone with a hike on edition 1, and an app that has come with a newer one since.
    private func phoneWithAnUpdatedApp(to number: Int) async throws -> Phone {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        try phone.updateApp {
            $0.number = number
            $0.maps["east"] = number
            $0.closed = ["a"]
        }
        return phone
    }

    /// There is no room to keep the edition of the second hike. That of the first must not come back for it.
    @Test(arguments: [true, false]) func aHikeNeverGetsTheEditionOfTheOneBefore(isFull: Bool) async throws {
        var phone = try await phoneWithAnUpdatedApp(to: 2)
        phone.free = FreeSpace.keptForTrails
        let disk = isFull ? Disk(willWrite: { throw POSIXError(.ENOSPC) }) : Disk()
        let library = phone.library(disk: disk)
        #expect(try await library.open(isHiking: true).number == 1)
        #expect(await library.hikeEnded()?.number == 2)
        #expect(phone.store.index(.edition) == nil)
        await library.hikeBegan(in: ["east"])
        let edition = try await phone.library(disk: disk).open(isHiking: true)
        #expect(edition.number == 2 && edition.hikes[0].access.status == .closed)
    }

    /// Whatever has left the edition of an earlier hike there, the next one removes it.
    @Test func aHikeBeginsWithoutTheEditionOfTheOneBefore() async throws {
        var phone = try await phoneWithAnUpdatedApp(to: 2)
        phone.free = FreeSpace.keptForTrails
        let old = try #require(phone.store.index(.edition))
        let library = phone.library()
        #expect(try await library.open(isHiking: true).number == 1)
        #expect(await library.hikeEnded()?.number == 2)
        try phone.store.set(.edition, to: old)
        await library.hikeBegan(in: ["east"])
        #expect(try await phone.library().open(isHiking: true).number == 2)
    }

    /// There was no room for its trails, and in those of the updated app the same trail is 2 km away. Nor does a hike go on
    /// that a version without editions began.
    @Test func aHikeOnlyGoesOnWithTheTrailsItBeganOn() async throws {
        var phone = try Phone(.make())
        phone.free = FreeSpace.keptForTrails
        let library = phone.library()
        let first = try await library.open(isHiking: false)
        let hike = try #require(try await first.hike("a"))
        await library.hikeBegan(in: ["east"])
        let hikes = HikeStore(root: try temporaryFolder())
        for edition in [first.number, nil] { try hikes.save(HikeRecording(hike: hike, startedAt: 0, edition: edition)) }
        #expect(hikes.all().map { $0.began(on: first) }.count { $0 } == 1)
        try phone.updateApp {
            $0.number = 2
            $0.lines["a"] = hike.lines[0].map { Coordinate(latitude: $0.latitude + 0.018, longitude: $0.longitude) }
        }
        let second = try await phone.library().open(isHiking: true)
        let moved = try #require(try await second.hike("a"))
        #expect(second.number == 2 && moved.lines != hike.lines)
        #expect(hikes.all().allSatisfy { !$0.began(on: second) })
    }

    /// Its files are there already, so it takes no more room.
    @Test func theNextHikeKeepsTheSameEditionOnAFullerPhone() async throws {
        var phone = try Phone(.make())
        let first = phone.library()
        _ = try await first.open(isHiking: true)
        await first.hikeBegan(in: ["east"])
        phone.free = FreeSpace.keptForTrails
        let library = phone.library()
        _ = try await library.open(isHiking: true)
        await library.hikeEnded()
        await library.hikeBegan(in: ["east"])
        #expect(phone.store.index(.edition)?.edition == 1)
        try phone.updateApp { $0.number = 2 }
        #expect(try await phone.library().open(isHiking: true).number == 1)
    }

    /// Edition 1 is used for the hike, 2 waits, and the app may have brought 3. On a full disk 2 can't take its place.
    @Test(arguments: [1, 3]) func allUseTheSameEditionWhenTheDiskIsFull(inTheApp: Int) async throws {
        let phone = try Phone(.make())
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        let first = phone.library()
        _ = try await first.open(isHiking: false)
        await first.hikeBegan(in: [])
        guard case .waitsForHike = try await first.getUpdate() else { return #expect(Bool(false)) }
        let newest = try MadeUpEdition.make {
            $0.number = inTheApp
            $0.maps["east"] = inTheApp
        }
        try phone.updateApp { $0 = newest }
        let isFull = Flag()
        let library = phone.library(disk: Disk(willWrite: { if isFull.isSet { throw POSIXError(.ENOSPC) } }))
        #expect(try await library.open(isHiking: true).number == 1)
        isFull.set(true)
        #expect(await library.hikeEnded()?.number == inTheApp)
        let edition = try #require(await library.edition)
        #expect(await library.newest?.number == edition.number)
        #expect(await library.map(of: "east")?.region == edition.region("east"))
        isFull.set(false)
        phone.server.set { $0.edition = newest }
        _ = phone.server.asked()
        try await library.getMap(of: "east", onCellular: false)
        #expect(await library.rest()["east"]?.files != nil)
        #expect(phone.server.asked() == [newest.name("basemap-east"), newest.name("terrain-east")])
        #expect(await library.edition?.number == inTheApp)
        // With room again, the one that waited is used, unless the app has a newer one.
        #expect(try await phone.library().open(isHiking: false).number == max(2, inTheApp))
    }

    /// An update that began when the phone had an older one.
    @Test func anUpdateNeverTakesTheEditionOfTheAppBack() async throws {
        let phone = try await phoneWithAnUpdatedApp(to: 3)
        let library = phone.library()
        #expect(try await library.open(isHiking: true).number == 1)
        phone.server.set {
            $0.edition = try! .make {
                $0.number = 2
                $0.closed = ["b"]
            }
            $0.isStuck = true
        }
        let updating = Task { try await library.getUpdate() }
        while phone.store.index(.fetching) == nil { try await Task.sleep(for: .milliseconds(1)) }
        #expect(await library.hikeEnded()?.number == 3)
        phone.server.set { $0.isStuck = false }
        guard case .upToDate = try await updating.value else { return #expect(Bool(false)) }
        #expect(await library.edition?.number == 3)
        #expect(phone.store.index(.next) == nil && phone.store.index(.fetching) == nil)
    }

    /// Changing to edition 2 has failed, so the next hike is on 1. It stays that for the maps too when the app is opened in
    /// the middle of it.
    @Test func aHikeGoesOnWithTheMapsOfItsEdition() async throws {
        let phone = try Phone(.make())
        let isFull = Flag()
        let first = phone.library(disk: Disk(willWrite: { if isFull.isSet { throw POSIXError(.ENOSPC) } }))
        _ = try await first.open(isHiking: false)
        try await first.getMap(of: "east", onCellular: false)
        #expect(await first.rest()["east"]?.files != nil)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        await first.hikeBegan(in: ["west"])
        guard case .waitsForHike = try await first.getUpdate() else { return #expect(Bool(false)) }
        #expect(await first.newest?.number == 1)
        isFull.set(true)
        #expect(await first.hikeEnded()?.number == 1)
        isFull.set(false)
        await first.hikeBegan(in: ["west"])
        let library = phone.library()
        let edition = try await library.open(isHiking: true)
        #expect(edition.number == 1)
        #expect(await library.newest?.number == 1)
        #expect(await library.map(of: "east")?.region == edition.region("east"))
        #expect(await library.map(of: "east")?.hasNewer == false)
        // Only after it the newer one is used, for everything.
        #expect(await library.hikeEnded()?.number == 2)
        #expect(await library.newest?.number == 2)
        #expect(await library.map(of: "east")?.hasNewer == true)
    }

    /// The app can come to the front between the moment the library knows of a hike and the moment the screens do.
    @Test func noUpdateBeginsDuringAHike() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        phone.server.set { $0.edition = try! .make { $0.number = 2 } }
        guard case .notNow = try await library.update() else { return #expect(Bool(false)) }
        // Nor when the app was closed and goes on with it.
        let again = phone.library()
        _ = try await again.open(isHiking: true)
        guard case .notNow = try await again.update() else { return #expect(Bool(false)) }
        #expect(phone.server.state.withLock { $0.looks } == 0)
        #expect(phone.server.asked().isEmpty)
        await again.hikeEnded()
        guard case .new = try await again.update() else { return #expect(Bool(false)) }
    }

    /// The server hasn't got the map any more that is asked for in the middle of a hike.
    @Test func nothingLooksForANewerEditionDuringAHike() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        try await library.getMap(of: "east", onCellular: false)
        #expect(await library.rest()["east"]?.download == .waitsForHike)
        #expect(phone.server.state.withLock { $0.looks } == 0 && phone.server.asked().isEmpty)
        // After it, it does, and the map comes.
        await library.hikeEnded()
        #expect(await library.rest()["east"]?.files != nil)
        #expect(await library.edition?.number == 2)
    }

    @Test func anUpdateStopsWhenAHikeBegins() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set {
            $0.edition = try! .make {
                $0.number = 2
                $0.closed = ["b"]
            }
            $0.isStuck = true
        }
        let updating = Task { try await library.update() }
        while phone.store.index(.fetching) == nil { try await Task.sleep(for: .milliseconds(1)) }
        await library.hikeBegan(in: ["east"])
        phone.server.set { $0.isStuck = false }
        guard case .notNow = try await updating.value else { return #expect(Bool(false)) }
        #expect(phone.server.asked().isEmpty)
        #expect(await library.edition?.number == 1)
        await library.hikeEnded()
        guard case .new = try await library.update() else { return #expect(Bool(false)) }
    }

    /// Cut off in the middle of an update that came in the middle of a hike, the hike is replayed over the same trails.
    @Test func aHikeIsReplayedOverTheTrailsItBeganOn() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        let hike = try #require(try await library.open(isHiking: false).hike("a"))
        let hikes = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: hike, startedAt: 0)
        try hikes.save(recording)
        await library.hikeBegan(in: ["east"])
        let place = hike.lines[0][0]
        let fixes = (0..<60).map { second in
            fix(Double(second), 0, 0).moved(to: place, east: Double(second) * 1.4)
        }
        var before = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: hike.course)
        for fix in fixes { before.ingest(fix) }
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.hikes["west"] = ["c", "d"]
                $0.closed = ["a"]
            }
            state.piecesLeft = 1
        }
        await #expect(throws: URLError.self) { try await library.getUpdate() }
        phone.server.set { $0.piecesLeft = .max }
        for isHere in [false, true] {
            let again = phone.library()
            let same = try #require(try await again.open(isHiking: true).hike(recording.hikeID))
            #expect(same == hike)
            var after = HikeTracker(graph: TrailGraph(hike: same), startedAt: 0, course: same.course)
            for fix in fixes { after.ingest(fix) }
            #expect(after.status == before.status && after.nearest == before.nearest && after.path == before.path)
            if !isHere { _ = try await again.getUpdate() }
        }
    }

    /// The hike ends at every single change to the disk of a second update, one after the other, while a first one waits
    /// already.
    @Test func theHikeCanEndAtAnyMomentOfAnUpdate() async throws {
        for moment in 0..<100 {
            let phone = try Phone(.make())
            let changes = Mutex(-1)
            let end = Mutex<(@Sendable () -> Void)?>(nil)
            let library = phone.library(
                disk: Disk {
                    let isNow = changes.withLock { changes in
                        defer { if changes >= 0 { changes += 1 } }
                        return changes == moment
                    }
                    if isNow { end.withLock { $0 }?() }
                })
            _ = try await library.open(isHiking: false)
            await library.hikeBegan(in: ["east"])
            phone.server.set { $0.edition = try! .make { $0.number = 2 } }
            guard case .waitsForHike = try await library.getUpdate() else { return #expect(Bool(false)) }
            phone.server.set { state in
                state.edition = try! .make {
                    $0.number = 3
                    $0.closed = ["a"]
                }
            }
            let ended = Mutex(false)
            end.withLock {
                $0 = {
                    // Waits for it if the library is free to do it now. If not, it comes next.
                    let isDone = DispatchSemaphore(value: 0)
                    Task.detached {
                        await library.hikeEnded()
                        ended.withLock { $0 = true }
                        isDone.signal()
                    }
                    _ = isDone.wait(timeout: .now() + .milliseconds(100))
                }
            }
            changes.withLock { $0 = 0 }
            _ = try await library.getUpdate()
            if changes.withLock({ $0 }) <= moment {
                #expect(moment > 3)
                return
            }
            while !ended.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
            let edition = try #require(await library.edition)
            #expect(edition.number == 3 && edition.hikes[0].access.status == .closed, "\(moment)")
            #expect(phone.store.index(.edition)?.edition == edition.number, "\(moment)")
            #expect(phone.store.index(.next) == nil, "\(moment)")
        }
        Issue.record("It never ended")
    }

    /// An update can be done before iOS has said what it still downloads.
    @Test func openingGivesTheEditionInUse() async throws {
        let phone = try Phone(.make())
        phone.server.set {
            $0.edition = try! .make { $0.number = 2 }
            $0.isSlowToStop = true
        }
        let library = phone.library()
        let opening = Task { try await library.open(isHiking: false) }
        while await library.edition == nil { try await Task.sleep(for: .milliseconds(1)) }
        guard case .new = try await library.update() else { return #expect(Bool(false)) }
        phone.server.set { $0.isSlowToStop = false }
        #expect(try await opening.value.number == 2)
    }

    // MARK: Maps

    /// A library with the map of the east, and a newer one on its way that takes its time to stop.
    private func libraryWithANewerMapOnItsWay() async throws -> (Phone, Library, RegionMap.Files) {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        let files = try #require(await library.rest()["east"]?.files)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        _ = try await library.update()
        phone.server.set { ($0.isStuck, $0.isDeaf) = (true, true) }
        try await library.getMap(of: "east", onCellular: false)
        try await Task.sleep(for: .milliseconds(20))
        return (phone, library, files)
    }

    @Test func aHikeThatBeginsWhileItsMapIsDeletedKeepsIt() async throws {
        let (phone, library, files) = try await libraryWithANewerMapOnItsWay()
        let deleting = Task { try await library.deleteMap(of: "east") }
        while await library.map(of: "east")?.download != nil { try await Task.sleep(for: .milliseconds(1)) }
        await library.hikeBegan(in: ["east"])
        phone.server.set { $0.isStuck = false }
        await #expect(throws: LibraryProblem.inUse) { try await deleting.value }
        #expect(await library.map(of: "east")?.files == files)
        #expect(FileManager.default.fileExists(atPath: files.basemap.path))
    }

    /// The hiker deletes a map and asks for it again before that is done. The new download has ended before the deletion
    /// goes on, or only after.
    @Test(arguments: [true, false]) func aMapAskedForWhileItIsDeletedIsThere(endsFirst: Bool) async throws {
        let phone = try Phone(.make())
        let (isWaiting, isHeld) = (Flag(), Flag(true))
        let library = Library(store: phone.store, quick: phone.server, slow: phone.server) {
            isWaiting.set(true)
            while isHeld.isSet { try? await Task.sleep(for: .milliseconds(1)) }
        }
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        #expect(await library.rest()["east"]?.files != nil)
        if !endsFirst {
            // There is something to download, and it doesn't come yet.
            phone.server.set { state in
                state.edition = try! .make {
                    $0.number = 2
                    $0.maps["east"] = 2
                }
            }
            _ = try await library.update()
            phone.server.set { $0.isStuck = true }
        }
        let deleting = Task { try await library.deleteMap(of: "east") }
        while !isWaiting.isSet { try await Task.sleep(for: .milliseconds(1)) }
        try await library.getMap(of: "east", onCellular: false)
        if endsFirst { #expect(await library.rest()["east"]?.download == nil) }
        isHeld.set(false)
        try await deleting.value
        phone.server.set { $0.isStuck = false }
        let map = try #require(await library.rest()["east"])
        let files = try #require(map.files)
        #expect(!map.hasNewer && map.download == nil)
        #expect(FileManager.default.fileExists(atPath: files.basemap.path))
        #expect(FileManager.default.fileExists(atPath: files.terrain.path))
    }

    /// A newer edition comes out while a map is on its way, and then something else is cleaned up.
    @Test func cleaningUpLeavesADownloadOfAnOlderMapAlone() async throws {
        let first = try MadeUpEdition.make()
        let phone = try Phone(first)
        var store = phone.store
        store.pieceSize = 1000
        let library = Library(store: store, quick: phone.server, slow: phone.server)
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.piecesUntilStuck = 3 }
        try await library.getMap(of: "east", onCellular: false)
        while phone.files("parts").count < 3 { try await Task.sleep(for: .milliseconds(1)) }
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
            // The server keeps old files for a while.
            state.edition.files.merge(first.files) { $1 }
        }
        guard case .new = try await library.update() else { return #expect(Bool(false)) }
        try await library.getMap(of: "west", onCellular: false)
        try await library.cancelMap(of: "west")
        #expect(phone.files("parts").count == 3)
        phone.server.set { $0.piecesUntilStuck = .max }
        let map = try #require(await library.rest()["east"])
        #expect(map.files != nil && map.hasNewer && map.download == nil)
    }

    @Test func aMapComesOnlyWhenAskedFor() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        #expect(await library.map(of: "east")?.region.mapBytes == 2 * 3000 + 24)
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        let files = try #require(map.files)
        #expect(map.download == nil && !map.hasNewer && map.bytesOnPhone == map.region.mapBytes)
        #expect(files.basemap.pathExtension == "pmtiles" && files.basemap.isFileURL)
        #expect(try Data(contentsOf: files.basemap).suffix(12) == Data("basemap east".utf8))
        #expect(await library.map(of: "west")?.files == nil)
        #expect(phone.server.asked().allSatisfy { $0.contains("east") })
        #expect(phone.files("parts").isEmpty)
        // It is there the next time, and needs no connection.
        phone.server.set { $0.isOffline = true }
        let again = phone.library()
        _ = try await again.open(isHiking: false)
        #expect(await again.map(of: "east")?.files == files)
    }

    /// Before there were regions the app had one map, unpacked.
    @Test func aMapFromAnEarlierVersionIsTakenOver() async throws {
        let phone = try Phone(.make())
        phone.server.set { $0.isOffline = true }
        let old = try temporaryFolder()
        let (basemap, terrain) = (old.appending(path: "basemap.pmtiles"), old.appending(path: "terrain.pmtiles"))
        try Data("old basemap".utf8).write(to: basemap)
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        // One that isn't whole is no map.
        await #expect(throws: LibraryProblem.self) {
            try await library.takeOver(basemap: basemap, terrain: terrain, as: "east")
        }
        #expect(await library.map(of: "east")?.files == nil)
        try Data("old terrain".utf8).write(to: terrain)
        // Nor is there one of a region that doesn't exist.
        try await library.takeOver(basemap: basemap, terrain: terrain, as: "south")
        try await library.takeOver(basemap: basemap, terrain: terrain, as: "east")
        let map = try #require(await library.map(of: "east"))
        #expect(map.hasNewer && map.bytesOnPhone == 22 && map.download == nil)
        #expect(FileManager.default.fileExists(atPath: basemap.path))
        try FileManager.default.removeItem(at: old)
        let again = phone.library()
        _ = try await again.open(isHiking: false)
        let files = try #require(await again.map(of: "east")?.files)
        #expect(try Data(contentsOf: files.basemap) == Data("old basemap".utf8))
        // Then it is like any other.
        phone.server.set { $0.isOffline = false }
        try await again.getMap(of: "east", onCellular: false)
        let new = try #require(await again.rest()["east"])
        #expect(!new.hasNewer && new.files != files)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        for url in [basemap, terrain] { try Data("older".utf8).write(to: url) }
        try await again.takeOver(basemap: basemap, terrain: terrain, as: "east")
        #expect(await again.map(of: "east")?.files == new.files)
    }

    @Test func theAppKnowsThatAMapMayUseCellular() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        try await library.getMap(of: "east", onCellular: false)
        #expect(await library.map(of: "east")?.usesCellular == false)
        try await library.getMap(of: "east", onCellular: true)
        #expect(await library.map(of: "east")?.usesCellular == true)
        phone.server.set { $0.isStuck = false }
        #expect(await library.rest()["east"]?.usesCellular == false)
    }

    /// What the UI tests use in place of a connection.
    @Test func aFolderCanBeWithoutAConnection() async throws {
        let edition = try MadeUpEdition.make()
        let phone = try Phone(edition)
        let folder = try temporaryFolder()
        for (name, data) in edition.files { try data.write(to: folder.appending(path: name)) }
        try edition.index.write(to: folder.appending(path: AppIndex.name))
        let (offline, cellular) = (folder.appending(path: "offline"), folder.appending(path: "cellular"))
        try Data().write(to: offline)
        let library = Library.forTests(root: phone.root, bundle: phone.bundle, from: folder, key: MadeUpEdition.key)
        _ = try await library.open(isHiking: false)
        await #expect(throws: LibraryProblem.noConnection) { try await library.update() }
        try Data().write(to: cellular)
        try FileManager.default.removeItem(at: offline)
        guard case .upToDate = try await library.update() else { return #expect(Bool(false)) }
        try await library.getMap(of: "east", onCellular: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await library.map(of: "east")?.files == nil)
        try await library.getMap(of: "east", onCellular: true)
        #expect(await library.rest()["east"]?.files != nil)
    }

    @Test func aNewerMapWaitsUntilTheHikerWantsIt() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        let old = try #require(await library.rest()["east"]?.files)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        _ = phone.server.asked()
        _ = try await library.update()
        #expect(phone.server.asked().isEmpty)
        var map = try #require(await library.map(of: "east"))
        #expect(map.hasNewer && map.files == old)
        // During a hike it only waits.
        await library.hikeBegan(in: ["east"])
        try await library.getMap(of: "east", onCellular: true)
        map = try #require(await library.rest()["east"])
        #expect(map.files == old && map.download == .waitsForHike && phone.server.asked().isEmpty)
        // Not even after the app was closed.
        let again = phone.library()
        _ = try await again.open(isHiking: true)
        #expect(await again.rest()["east"]?.files == old)
        #expect(FileManager.default.fileExists(atPath: old.basemap.path))
        await again.hikeEnded()
        map = try #require(await again.rest()["east"])
        #expect(map.files != old && !map.hasNewer && map.download == nil)
        // A screen may still show the old one, so it goes with the next launch.
        #expect(FileManager.default.fileExists(atPath: old.basemap.path))
        _ = try await phone.library().open(isHiking: false)
        #expect(!FileManager.default.fileExists(atPath: old.basemap.path))
    }

    /// Started without the map of its region, which waited for Wi-Fi. That comes back during the hike.
    @Test(arguments: [false, true]) func aMapOnItsWayWaitsUntilTheHikeHasEnded(isClosed: Bool) async throws {
        let phone = try Phone(.make())
        var library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        try await library.getMap(of: "east", onCellular: false)
        try await Task.sleep(for: .milliseconds(20))
        await library.hikeBegan(in: ["east"])
        if isClosed {
            library = phone.library()
            // The app was closed before iOS had been told to stop.
            phone.server.set { ($0.goesOnWith, $0.isSlowToStop) = (["a map"], true) }
            let server = phone.server
            Task {
                try await Task.sleep(for: .milliseconds(50))
                server.set { $0.isSlowToStop = false }
            }
            _ = try await library.open(isHiking: true)
            // The hike only goes on after that.
            #expect(phone.server.state.withLock { $0.goesOnWith } == [])
        }
        phone.server.set { $0.isStuck = false }
        // Whatever could make it go on, and one more that is asked for only now.
        await library.appIsInFront(true)
        await library.goOn()
        for region in ["east", "west"] { try await library.getMap(of: region, onCellular: true) }
        try await Task.sleep(for: .milliseconds(50))
        let maps = await library.rest()
        for region in ["east", "west"] {
            #expect(maps[region]?.files == nil && maps[region]?.download == .waitsForHike)
        }
        #expect(phone.server.asked().isEmpty)
        // iOS doesn't go on by itself either.
        #expect(phone.server.state.withLock { $0.goesOnWith } == [])
        // By itself after the hike, though nobody asks again.
        await library.hikeEnded()
        let after = await library.rest()
        for region in ["east", "west"] { #expect(after[region]?.files != nil && after[region]?.download == nil) }
        #expect(phone.server.asked().count == 4)
    }

    /// All of it but the last piece was here. The hike begins while iOS still has to be told to stop, and is a short one.
    @Test func aDownloadGoesOnWithWhatHasComeBeforeTheHike() async throws {
        let phone = try Phone(.make())
        var store = phone.store
        store.pieceSize = 1000
        let library = Library(store: store, quick: phone.server, slow: phone.server)
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.piecesUntilStuck = 5 }
        try await library.getMap(of: "east", onCellular: false)
        while phone.server.state.withLock({ $0.asked.count }) < 5 { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(20))
        phone.server.set { ($0.isDeaf, $0.isSlowToStop) = (true, true) }
        _ = phone.server.asked()
        await library.hikeBegan(in: ["east"])
        #expect(await library.map(of: "east")?.download == .waitsForHike)
        await library.hikeEnded()
        phone.server.set { ($0.isSlowToStop, $0.isDeaf, $0.piecesUntilStuck) = (false, false, .max) }
        let map = try #require(await library.rest()["east"])
        #expect(map.files != nil && map.download == nil)
        #expect(phone.server.asked().count == 3)
    }

    private func isWaiting(_ map: RegionMap?) -> Bool {
        if case .waitsForOthers = map?.download { true } else { false }
    }

    private func isRunning(_ map: RegionMap?) -> Bool { if case .running = map?.download { true } else { false } }

    @Test func mapsComeOneAfterTheOther() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        // As they were asked for, and not by name.
        for region in ["west", "east"] { try await library.getMap(of: region, onCellular: false) }
        #expect(isRunning(await library.map(of: "west")))
        #expect(isWaiting(await library.map(of: "east")))
        try await Task.sleep(for: .milliseconds(20))
        #expect(phone.server.asked().allSatisfy { $0.contains("west") })
        // The next one takes the place of one that is paused, and that waits behind it when it goes on.
        try await library.pauseMap(of: "west")
        #expect(isRunning(await library.map(of: "east")))
        try await library.getMap(of: "west", onCellular: false)
        #expect(isWaiting(await library.map(of: "west")))
        // And of one that is cancelled.
        try await library.cancelMap(of: "east")
        #expect(isRunning(await library.map(of: "west")))
        try await library.getMap(of: "east", onCellular: false)
        phone.server.set { $0.isStuck = false }
        let maps = await library.rest()
        for region in ["east", "west"] { #expect(maps[region]?.files != nil && maps[region]?.download == nil) }
    }

    @Test func aMapThatWaitsForWiFiDoesNotHoldUpOneThatNeedsNone() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        for region in ["west", "east"] { try await library.getMap(of: region, onCellular: false) }
        #expect(isWaiting(await library.map(of: "east")))
        try await library.getMap(of: "east", onCellular: true)
        for region in ["west", "east"] { #expect(isRunning(await library.map(of: region))) }
        phone.server.set { $0.isStuck = false }
        _ = await library.rest()
    }

    /// iOS doesn't let the app ask for the next one while it is closed.
    @Test func allMapsGoOnWhenTheAppGoesAway() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        for region in ["west", "east"] { try await library.getMap(of: region, onCellular: false) }
        await library.appIsInFront(false)
        for region in ["west", "east"] { #expect(isRunning(await library.map(of: region))) }
        phone.server.set { $0.isStuck = false }
        let maps = await library.rest()
        for region in ["east", "west"] { #expect(maps[region]?.files != nil) }
    }

    @Test func aMapThatFailsDoesNotHoldUpTheNext() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { state in
            for name in state.edition.files.keys where name.contains("-west") && !name.hasPrefix("trails") {
                state.edition.files[name] = nil
            }
        }
        for region in ["west", "east"] { try await library.getMap(of: region, onCellular: false) }
        let maps = await library.rest()
        #expect(maps["east"]?.files != nil)
        guard case .failed = maps["west"]?.download else { return #expect(Bool(false)) }
    }

    @Test func aPausedDownloadStaysPausedAfterAHike() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        try await library.getMap(of: "east", onCellular: false)
        await library.hikeBegan(in: ["east"])
        try await library.pauseMap(of: "east")
        phone.server.set { $0.isStuck = false }
        await library.hikeEnded()
        #expect(await library.rest()["east"]?.download == .paused(received: 0))
        #expect(phone.server.asked().isEmpty)
    }

    /// Its files are only here once, so whoever has them must not remove them then.
    @Test func aMapFromAnEarlierVersionIsNotTakenOverDuringAHike() async throws {
        let edition = try MadeUpEdition.make()
        let phone = try Phone(edition)
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        let folder = try temporaryFolder()
        let files = ["basemap", "terrain"].map { folder.appending(path: $0) }
        for file in files {
            try #require(edition.files[edition.name("\(file.lastPathComponent)-east")]).write(to: file)
        }
        await #expect(throws: LibraryProblem.inUse) {
            try await library.takeOver(basemap: files[0], terrain: files[1], as: "east")
        }
        #expect(await library.map(of: "east")?.files == nil)
        await library.hikeEnded()
        try await library.takeOver(basemap: files[0], terrain: files[1], as: "east")
        #expect(await library.map(of: "east")?.files != nil)
    }

    @Test func aMapTheHikeNeedsCannotBeDeleted() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        // The files of the edition are kept for the hike too.
        let edition = Set(
            try AppIndex(signed: phone.server.state.withLock { $0.edition.index }, keys: [MadeUpEdition.key])
                .stateFiles.map(\.sha256))
        func maps() -> [String] {
            phone.files("files").filter { !edition.contains($0.components(separatedBy: ".")[0]) }
        }
        _ = try await library.open(isHiking: false)
        for region in ["east", "west"] { try await library.getMap(of: region, onCellular: false) }
        _ = await library.rest()
        await library.hikeBegan(in: ["east"])
        await #expect(throws: LibraryProblem.inUse) { try await library.deleteMap(of: "east") }
        #expect(await library.map(of: "east")?.files != nil)
        try await library.deleteMap(of: "west")
        #expect(maps().count == 2)
        await library.hikeEnded()
        try await library.deleteMap(of: "east")
        #expect(maps().isEmpty)
        #expect(await library.map(of: "east")?.files == nil)
        // Its trails stay.
        #expect(try await library.edition?.hikes(in: "east").count == 2)
    }

    /// In pieces of 1,000 bytes, of which each file has four.
    @Test func aDownloadGoesOnWhereItBrokeOff() async throws {
        let phone = try Phone(.make())
        func library() -> Library {
            var store = phone.store
            store.pieceSize = 1000
            return Library(store: store, quick: phone.server, slow: phone.server)
        }
        let first = library()
        _ = try await first.open(isHiking: false)
        phone.server.set { $0.piecesLeft = 5 }
        try await first.getMap(of: "east", onCellular: false)
        let map = try #require(await first.rest()["east"])
        guard case .failed(.noConnection, let received) = map.download else { return #expect(Bool(false)) }
        #expect(received > 0 && received < map.region.mapBytes && map.files == nil)
        phone.server.set { $0.piecesLeft = .max }
        _ = phone.server.asked()
        // By itself, when the app is opened again.
        let again = library()
        _ = try await again.open(isHiking: false)
        #expect(await again.rest()["east"]?.files != nil)
        #expect(phone.server.asked().count == 3)
        #expect(phone.files("parts").isEmpty)
    }

    @Test func damagedOnTheWayItStartsAgainOnce() async throws {
        let edition = try MadeUpEdition.make()
        let phone = try Phone(edition)
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let name = edition.name("terrain-east")
        phone.server.set { $0.damaged = [name: 2] }
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        #expect(map.download == .failed(.damaged(name), received: map.region.basemap.bytes))
        #expect(map.files == nil)
        phone.server.set { $0.damaged = [name: 1] }
        await library.goOn()
        #expect(await library.rest()["east"]?.files != nil)
    }

    @Test func aPausedDownloadWaitsAndACancelledOneIsGone() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        try await library.getMap(of: "east", onCellular: false)
        try await library.pauseMap(of: "east")
        #expect(await library.map(of: "east")?.download == .paused(received: 0))
        let again = phone.library()
        _ = try await again.open(isHiking: false)
        #expect(await again.rest()["east"]?.download == .paused(received: 0))
        try await again.getMap(of: "east", onCellular: false)
        try await again.cancelMap(of: "east")
        #expect(await again.map(of: "east")?.download == nil)
        phone.server.set { $0.isStuck = false }
        #expect(await again.rest()["east"]?.files == nil)
        #expect(phone.files("parts").isEmpty && phone.files("files").isEmpty)
    }

    @Test func aMapThatGoesOnKeepsToWhatWasSaidLast() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        func usesCellular() async -> Bool? { await library.map(of: "east")?.usesCellular }
        // Nobody has said anything yet.
        try await library.getMap(of: "east", onCellular: nil)
        #expect(await usesCellular() == false)
        try await library.getMap(of: "east", onCellular: true)
        try await library.pauseMap(of: "east")
        try await library.getMap(of: "east", onCellular: nil)
        #expect(await usesCellular() == true)
        // The switch while it is paused.
        try await library.pauseMap(of: "east")
        try await library.setCellular(false, for: "east")
        #expect(await library.map(of: "east")?.download == .paused(received: 0))
        try await library.getMap(of: "east", onCellular: nil)
        #expect(await library.map(of: "east")?.download == .running(received: 0))
        #expect(await usesCellular() == false)
        // Told after it has gone on, it stops and goes on without. Until then it can have asked for something: whoever
        // calls this has to keep the order.
        try await library.getMap(of: "east", onCellular: true)
        try await library.pauseMap(of: "east")
        try await library.getMap(of: "east", onCellular: nil)
        try await library.setCellular(false, for: "east")
        #expect(await usesCellular() == false)
        try await library.cancelMap(of: "east")
    }

    /// The server has replaced it since the phone last looked.
    @Test func aMapThatIsGoneIsLookedForInANewerEdition() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
            }
        }
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        #expect(map.files != nil && !map.hasNewer)
        #expect(await library.edition?.number == 2)
        // Without one, it says so.
        let west = map.region.id == "east" ? "west" : ""
        phone.server.set { $0.missing = Set($0.edition.files.keys) }
        try await library.getMap(of: west, onCellular: false)
        guard case .failed(.missing, _) = await library.rest()[west]?.download else { return #expect(Bool(false)) }
    }

    /// Nobody has asked for the newer edition then, but every screen has to show its closures.
    @Test func aScreenIsToldOfAnEditionThatAMapBringsIn() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        var editions = await library.editions().makeAsyncIterator()
        #expect(await editions.next()?.number == 1)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.maps["east"] = 2
                $0.closed = ["a"]
            }
        }
        try await library.getMap(of: "east", onCellular: false)
        let edition = await editions.next()
        #expect(edition?.number == 2 && edition?.hikes[0].access.status == .closed)
    }

    @Test func aFullPhoneIsNoticedBeforeAnythingIsFetched() async throws {
        var phone = try Phone(.make())
        phone.free = FreeSpace.kept + 100
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        guard case .failed(.noSpace(let bytes), received: 0) = await library.rest()["east"]?.download else {
            return #expect(Bool(false))
        }
        #expect(bytes > 5000)
        phone.server.set { state in
            state.edition = try! .make {
                $0.number = 2
                $0.closed = ["a"]
            }
        }
        // Closures still come as long as there is any room for them.
        phone.free = FreeSpace.keptForTrails
        let fuller = phone.library()
        _ = try await fuller.open(isHiking: false)
        await #expect(throws: LibraryProblem.self) { try await fuller.update() }
        #expect(phone.server.asked().isEmpty)
        #expect(await fuller.edition?.number == 1)
        guard case .new = try await library.update() else { return #expect(Bool(false)) }
    }

    @Test func aScreenIsToldWhatChanges() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let changes = await library.changes()
        try await library.getMap(of: "west", onCellular: false)
        for await regions in changes where regions.last?.files != nil { break }
        #expect(await library.map(of: "west")?.files != nil)
    }
}

private final class Flag: Sendable {
    private let value: Mutex<Bool>
    init(_ isSet: Bool = false) { value = Mutex(isSet) }
    var isSet: Bool { value.withLock { $0 } }
    func set(_ isSet: Bool) { value.withLock { $0 = isSet } }
}

extension GPSFix {
    fileprivate func moved(to place: Coordinate, east: Double) -> GPSFix {
        let step = at(east, 0)
        return GPSFix(
            t: t, latitude: place.latitude, longitude: place.longitude + step.longitude + 83.5, horizontalAccuracy: 5,
            speed: 1.4)
    }
}
