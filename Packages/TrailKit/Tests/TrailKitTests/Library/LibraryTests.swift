import CryptoKit
import Foundation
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

struct LibraryTests {
    // MARK: Editions

    @Test func theEditionInTheAppIsThereWithoutAConnection() async throws {
        let phone = try Phone(.make())
        phone.server.set { $0.isOffline = true }
        let library = phone.library()
        let edition = try await library.open(isHiking: false)
        #expect(edition.number == 1 && edition.attribution == "© Everyone")
        #expect(try Data(contentsOf: edition.overview) == Data("coarse map".utf8))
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
        guard case .waitsForHike = try await library.update() else { return #expect(Bool(false)) }
        #expect(await library.edition?.number == 1)
        // The app was closed in the middle of the hike and goes on with it.
        let again = phone.library()
        let edition = try await again.open(isHiking: true)
        #expect(edition.number == 1 && edition.hikes[0].access.status == .noClosureListed)
        guard case .waitsForHike = try await again.update() else { return #expect(Bool(false)) }
        #expect(await again.hikeEnded()?.number == 2)
        #expect(try await phone.library().open(isHiking: false).hikes[0].access.status == .closed)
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
        await #expect(throws: LibraryProblem.noConnection) { try await library.update() }
        phone.server.set { $0.piecesLeft = .max }
        for isHere in [false, true] {
            let again = phone.library()
            let same = try #require(try await again.open(isHiking: true).hike(recording.hikeID))
            #expect(same == hike)
            var after = HikeTracker(graph: TrailGraph(hike: same), startedAt: 0, course: same.course)
            for fix in fixes { after.ingest(fix) }
            #expect(after.status == before.status && after.nearest == before.nearest && after.path == before.path)
            if !isHere { _ = try await again.update() }
        }
    }

    // MARK: Maps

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
        // During a hike there it comes, but isn't used.
        await library.hikeBegan(in: ["east"])
        try await library.getMap(of: "east", onCellular: true)
        map = try #require(await library.rest()["east"])
        #expect(map.files == old && map.download == .waitsForHike)
        // Not even after the app was closed.
        let again = phone.library()
        _ = try await again.open(isHiking: true)
        #expect(await again.rest()["east"]?.files == old)
        #expect(FileManager.default.fileExists(atPath: old.basemap.path))
        await again.hikeEnded()
        map = try #require(await again.map(of: "east"))
        #expect(map.files != old && !map.hasNewer && map.download == nil)
        // A screen may still show the old one, so it goes with the next launch.
        #expect(FileManager.default.fileExists(atPath: old.basemap.path))
        _ = try await phone.library().open(isHiking: false)
        #expect(!FileManager.default.fileExists(atPath: old.basemap.path))
    }

    @Test func aMapTheHikeNeedsCannotBeDeleted() async throws {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        for region in ["east", "west"] { try await library.getMap(of: region, onCellular: false) }
        _ = await library.rest()
        await library.hikeBegan(in: ["east"])
        await #expect(throws: LibraryProblem.inUse) { try await library.deleteMap(of: "east") }
        #expect(await library.map(of: "east")?.files != nil)
        try await library.deleteMap(of: "west")
        #expect(phone.files("files").count == 2)
        await library.hikeEnded()
        try await library.deleteMap(of: "east")
        #expect(phone.files("files").isEmpty)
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

extension GPSFix {
    fileprivate func moved(to place: Coordinate, east: Double) -> GPSFix {
        let step = at(east, 0)
        return GPSFix(
            t: t, latitude: place.latitude, longitude: place.longitude + step.longitude + 83.5, horizontalAccuracy: 5,
            speed: 1.4)
    }
}
