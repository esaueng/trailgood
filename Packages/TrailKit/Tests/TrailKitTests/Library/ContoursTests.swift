import Foundation
import Testing

@testable import TrailKit

/// Height lines: a file of a region's map that not every edition has, and not every map on a phone.
@Suite(.timeLimit(.minutes(2))) struct ContoursTests {
    /// The part of an index that the apps before height lines read, as it was in them. They are on phones and go on asking for it.
    private struct EarlierIndex: Decodable {
        struct File: Decodable, Equatable { var name: String, bytes: Int, sha256: String }
        struct Region: Decodable {
            let id: String
            let name: String
            let counties: [String]
            let hikes: Int
            let area: TrailKit.Region.Area
            let trails: File
            let basemap: File
            let terrain: File

            private enum CodingKeys: String, CodingKey {
                case id, name, counties, hikes, trails, basemap, terrain
                case area = "bbox"
            }
        }
        var format: Int
        var edition: Int
        var published: String
        var catalog, closures, attribution, overview: File
        var regions: [Region]
    }

    @Test func anEarlierAppReadsAnIndexWithHeightLines() throws {
        func read(_ edition: MadeUpEdition) throws -> EarlierIndex {
            let payload = try AppIndex.payload(of: edition.index, keys: [MadeUpEdition.key])
            return try JSONDecoder().decode(EarlierIndex.self, from: payload)
        }
        let without = try read(.make())
        let with = try read(.make { $0.contours = ["east": 1, "west": 1] })
        #expect(with.format == AppIndex.format && with.edition == 1)
        #expect(with.regions.map(\.id) == ["east", "west"])
        #expect(with.regions.map(\.basemap) == without.regions.map(\.basemap))
        #expect(with.regions.map(\.terrain) == without.regions.map(\.terrain))
        #expect(with.catalog == without.catalog && with.overview == without.overview)
    }

    @Test func anIndexCanBeWithoutHeightLines() throws {
        let edition = try MadeUpEdition.make { $0.contours = ["east": 1] }
        let index = try AppIndex(signed: edition.index, keys: [MadeUpEdition.key])
        #expect(index.regions.map { $0.contours != nil } == [true, false])
        #expect(index.regions[0].mapBytes == index.regions[1].mapBytes + "contours east 1".utf8.count)
        // Neither the trails that every phone gets nor what goes to the watch.
        #expect(!(index.stateFiles + index.trailFiles).contains { $0.name.hasPrefix("contours") })
    }

    /// A map is good without them, so what is wrong with them is no reason to refuse all new trails and closures.
    @Test func heightLinesThatCannotBeReadAreLeftOut() async throws {
        let (name, hash) = ("contours-east.pmtiles", String(repeating: "a", count: 64))
        let entries: [Any] = [
            ["name": "../x", "bytes": 3, "sha256": hash], ["name": name, "bytes": 3],
            ["name": name, "bytes": "3", "sha256": hash], ["name": name, "bytes": 3, "sha256": "../../x"],
            ["name": name, "bytes": AppIndex.largestFile + 1, "sha256": hash], name, 7, [], NSNull(),
        ]
        for entry in entries {
            func change(_ kind: String) throws -> MadeUpEdition {
                try .make({ $0.contours = ["east": 1, "west": 1] }) { payload in
                    var regions = payload["regions"] as! [[String: Any]]
                    regions[0][kind] = entry
                    payload["regions"] = regions
                }
            }
            let edition = try change("contours")
            let index = try AppIndex(signed: edition.index, keys: [MadeUpEdition.key])
            #expect(index.regions.map { $0.contours != nil } == [false, true], "\(entry)")
            // Every other file has to be right.
            #expect(throws: LibraryProblem.damaged(AppIndex.name), "\(entry)") {
                try AppIndex(signed: change("terrain").index, keys: [MadeUpEdition.key])
            }
            // Its map comes whole, and nobody asks for the lines.
            let phone = try Phone(edition)
            let library = phone.library()
            _ = try await library.open(isHiking: false)
            try await library.getMap(of: "east", onCellular: false)
            let map = try #require(await library.rest()["east"])
            #expect(map.files != nil && map.contoursToGet == nil && !map.hasNewer, "\(entry)")
            #expect(phone.server.asked() == [edition.name("basemap-east"), edition.name("terrain-east")], "\(entry)")
        }
    }

    enum Loss: CaseIterable { case missing, damaged }

    @Test(arguments: Loss.allCases) func aMapComesWithoutHeightLinesThatFail(_ loss: Loss) async throws {
        let edition = try MadeUpEdition.make { $0.contours = ["east": 1] }
        let lines = edition.name("contours-east")
        let phone = try Phone(edition)
        phone.server.set { if loss == .missing { $0.missing = [lines] } else { $0.damaged = [lines: .max] } }
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        #expect(map.files != nil && map.files?.contours == nil && map.download == nil)
        // They are still to get, and nothing of them is left.
        #expect(map.hasNewer && map.contoursToGet == 15 && map.bytesToGet == 15)
        #expect(phone.files("parts").isEmpty)
        // Alone they fail, as nothing else would come of it.
        try await library.getContours(of: "east", onCellular: false)
        let after = try #require(await library.rest()["east"])
        #expect(after.download == .failed(loss == .missing ? .missing(lines) : .damaged(lines), received: 0))
        #expect(after.files == map.files)
        phone.server.set { ($0.missing, $0.damaged) = ([], [:]) }
        await library.goOn()
        #expect(await library.rest()["east"]?.files?.contours != nil)
    }

    /// Those that are here stay until others take their place.
    @Test func aNewerMapKeepsTheHeightLinesWhenTheNewOnesFail() async throws {
        let phone = try Phone(.make { $0.contours = ["east": 1] })
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        let before = try #require(await library.rest()["east"]?.files)
        let next = try MadeUpEdition.make { ($0.number, $0.maps["east"], $0.contours) = (2, 2, ["east": 2]) }
        phone.server.set { ($0.edition, $0.missing) = (next, [next.name("contours-east")]) }
        _ = try await library.update()
        try await library.getMap(of: "east", onCellular: false)
        let after = try #require(await library.rest()["east"])
        #expect(after.files?.contours == before.contours && after.files?.basemap != before.basemap)
        #expect(after.download == nil && after.hasNewer && after.bytesToGet == 15)
    }

    /// The server has replaced them since the phone last looked.
    @Test func heightLinesThatAreGoneAreLookedForInANewerEdition() async throws {
        let phone = try Phone(.make { $0.contours = ["east": 1] })
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.edition = try! .make { ($0.number, $0.contours) = (2, ["east": 2]) } }
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        #expect(try Data(contentsOf: #require(map.files?.contours)) == Data("contours east 2".utf8) && !map.hasNewer)
    }

    /// Without the lines it would be whole, but a bad signal is no reason to leave them out.
    @Test func aLostConnectionStillStopsTheWholeMap() async throws {
        let edition = try MadeUpEdition.make { $0.contours = ["east": 1] }
        let phone = try Phone(edition)
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.broken = [edition.name("contours-east")] }
        try await library.getMap(of: "east", onCellular: false)
        let map = try #require(await library.rest()["east"])
        guard case .failed(.noConnection, _) = map.download else { return #expect(Bool(false)) }
        #expect(map.files == nil)
    }

    @Test func aNewMapComesWithItsHeightLines() async throws {
        let phone = try Phone(.make { $0.contours = ["east": 1] })
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        #expect(await library.map(of: "east")?.bytesToGet == 2 * 3000 + 24 + 15)
        try await library.getMap(of: "east", onCellular: false)
        try await library.getMap(of: "west", onCellular: false)
        let maps = await library.rest()
        let (east, west) = (try #require(maps["east"]), try #require(maps["west"]))
        let lines = try #require(east.files?.contours)
        #expect(try Data(contentsOf: lines) == Data("contours east 1".utf8) && east.files?.region == "east")
        #expect(east.bytesOnPhone == east.region.mapBytes && east.bytesToGet == 0 && !east.hasNewer)
        // There are none for it, so nothing is offered.
        #expect(west.files != nil && west.files?.contours == nil && west.contoursToGet == nil && !west.hasNewer)
    }

    /// A phone with a map from before there were height lines, whose files are in `maps.json` without them.
    private func phoneWithAnEarlierMap(_ change: (inout MadeUpEdition) -> Void = { _ in }) async throws -> Phone {
        let phone = try Phone(.make())
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        _ = await library.rest()
        #expect(!(try String(contentsOf: phone.root.appending(path: "maps.json"), encoding: .utf8)).contains("contours"))
        let next = try MadeUpEdition.make {
            ($0.number, $0.contours) = (2, ["east": 1])
            change(&$0)
        }
        phone.server.set { $0.edition = next }
        _ = try await library.update()
        _ = phone.server.asked()
        return phone
    }

    @Test func whoHasTheMapOnlyGetsTheHeightLines() async throws {
        let phone = try await phoneWithAnEarlierMap()
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let before = try #require(await library.map(of: "east"))
        #expect(before.hasNewer && before.contoursToGet == 15 && before.bytesToGet == 15)
        // As "Keep them up to date" does.
        try await library.getMap(of: "east", onCellular: false)
        let after = try #require(await library.rest()["east"])
        #expect(phone.server.asked().allSatisfy { $0.hasPrefix("contours-east") })
        #expect(after.files?.contours != nil && after.files?.basemap == before.files?.basemap)
        #expect(!after.hasNewer && after.contoursToGet == nil && after.bytesOnPhone == after.region.mapBytes)
        // It is so after the next start too.
        let again = phone.library()
        _ = try await again.open(isHiking: false)
        #expect(await again.map(of: "east")?.files == after.files)
    }

    /// A map gets a new base map every week, and nobody has to load that to see heights.
    @Test func theHeightLinesOfAnOldMapComeAlone() async throws {
        let phone = try await phoneWithAnEarlierMap { $0.maps["east"] = 2 }
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        let before = try #require(await library.map(of: "east"))
        #expect(before.bytesToGet == before.region.mapBytes)
        phone.server.set { $0.isStuck = true }
        try await library.getContours(of: "east", onCellular: false)
        let during = try #require(await library.map(of: "east"))
        #expect(during.bytesToGet == 15 && during.getsOnlyContours && during.download == .running(received: 0) && !during.usesCellular)
        try await library.pauseMap(of: "east")
        // It stays only the lines after a pause, over cellular and in the app that is opened again.
        let again = phone.library()
        _ = try await again.open(isHiking: false)
        #expect(await again.map(of: "east")?.download == .paused(received: 0))
        phone.server.set { $0.isStuck = false }
        try await again.getMap(of: "east", onCellular: true)
        let after = try #require(await again.rest()["east"])
        #expect(phone.server.asked().allSatisfy { $0.hasPrefix("contours-east") })
        #expect(after.files?.contours != nil && after.files?.basemap == before.files?.basemap)
        // The newer map is still offered, by its own size.
        #expect(after.hasNewer && after.bytesToGet == after.region.mapBytes - 15 && after.download == nil)
    }

    @Test func aMapOnItsWayIsNotCutDownToItsHeightLines() async throws {
        let phone = try await phoneWithAnEarlierMap { $0.maps["east"] = 2 }
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        phone.server.set { $0.isStuck = true }
        try await library.getMap(of: "east", onCellular: false)
        try await library.getContours(of: "east", onCellular: false)
        phone.server.set { $0.isStuck = false }
        let after = try #require(await library.rest()["east"])
        #expect(!after.hasNewer && after.bytesOnPhone == after.region.mapBytes)
    }

    @Test func onlyAMapThatIsHereGetsHeightLines() async throws {
        let phone = try await phoneWithAnEarlierMap()
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await #expect(throws: LibraryProblem.noRegion) { try await library.getContours(of: "west", onCellular: false) }
        #expect(await library.map(of: "west")?.download == nil)
    }

    @Test func aDeletedMapTakesItsHeightLinesAlong() async throws {
        let phone = try Phone(.make { $0.contours = ["east": 1, "west": 1] })
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        for region in ["east", "west"] { try await library.getMap(of: region, onCellular: false) }
        _ = await library.rest()
        func kept() -> Int { phone.files("files").count { $0.hasSuffix("pmtiles") } }
        #expect(kept() == 6)
        try await library.deleteMap(of: "east")
        #expect(kept() == 3)
        #expect(await library.map(of: "west")?.files?.contours != nil)
    }

    /// Nor does it go when the app cleans up, or when an edition has none.
    @Test func theHeightLinesStayWhenAnEditionHasNone() async throws {
        let phone = try Phone(.make { $0.contours = ["east": 1] })
        var library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: false)
        _ = await library.rest()
        phone.server.set { $0.edition = try! .make { ($0.number, $0.maps["east"]) = (2, 2) } }
        _ = try await library.update()
        try await library.getMap(of: "east", onCellular: false)
        #expect(await library.rest()["east"]?.files?.contours != nil)
        library = phone.library()
        _ = try await library.open(isHiking: false)
        let map = try #require(await library.map(of: "east"))
        #expect(map.files?.contours != nil && !map.hasNewer)
        // When the file is lost, the map is still good.
        try FileManager.default.removeItem(at: #require(map.files?.contours))
        library = phone.library()
        _ = try await library.open(isHiking: false)
        #expect(await library.map(of: "east")?.files?.contours == nil)
        #expect(await library.map(of: "east")?.files != nil)
    }

    @Test func theHeightLinesWaitForTheHike() async throws {
        let phone = try await phoneWithAnEarlierMap()
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        await library.hikeBegan(in: ["east"])
        // The edition of the hike.
        try await library.getContours(of: "east", onCellular: true)
        #expect(await library.map(of: "east")?.download == .waitsForHike)
        #expect(phone.server.asked().isEmpty)
        await library.hikeEnded()
        #expect(await library.rest()["east"]?.files?.contours != nil)
    }
}
