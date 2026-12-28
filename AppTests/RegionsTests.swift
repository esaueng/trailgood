import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// The map of the regions has to fit the trails the app comes with.
struct RegionOutlineTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let file = root.appending(path: "App/Resources/Regions/regions.geojson")
    private let outlines = RegionOutline.read(file)

    private func region(_ latitude: Double, _ longitude: Double, within reach: Double = 3000) -> Region.ID? {
        RegionOutline.region(at: Coordinate(latitude: latitude, longitude: longitude), within: reach, of: outlines)
    }

    @Test func everyRegionHasItsOutline() throws {
        struct Index: Decodable { let payload: Data }
        struct Payload: Decodable {
            struct Region: Decodable { let id: String }
            let regions: [Region]
        }
        let index = try Data(contentsOf: Self.root.appending(path: "Pack/Trails/index-1.json"))
        let payload = try JSONDecoder().decode(Payload.self, from: JSONDecoder().decode(Index.self, from: index).payload)
        #expect(Set(outlines.map(\.id)) == Set(payload.regions.map(\.id)))
        #expect(outlines.count == payload.regions.count)
        let bytes = try #require(try Self.file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(bytes < 200_000)
    }

    @Test func aPlaceIsInItsRegion() {
        #expect(region(44.763, -85.62) == "grand-traverse")
        #expect(region(45.062, -83.433) == "northeast-michigan")
        #expect(region(48.0, -88.8) == "isle-royale")
        #expect(region(42.331, -83.046) == "southeast-michigan")
        #expect(region(46.544, -87.395) == "central-upper-peninsula")
        // Chicago, and the middle of Lake Michigan.
        #expect(region(41.88, -87.63) == nil)
        #expect(region(43.5, -87.0) == nil)
        // A finger beside the island means the island.
        #expect(region(48.15, -88.8) == nil)
        #expect(region(48.15, -88.8, within: 25_000) == "isle-royale")
    }

    @Test func everySignIsInItsRegion() {
        for outline in outlines {
            #expect(region(outline.middle.latitude, outline.middle.longitude) == outline.id)
            #expect(outline.distance(from: outline.middle) == 0)
        }
    }
}

/// "Only on Wi-Fi" and "Keep them up to date".
@MainActor @Suite(.serialized)
struct MapSwitchTests {
    private func here(_ change: (inout TestEdition) -> Void = { _ in }) async throws -> (TestEdition, Library, Maps) {
        var edition = try TestEdition()
        change(&edition)
        let root = edition.folder.deletingLastPathComponent().appending(path: "Library", directoryHint: .isDirectory)
        let key = try #require(SigningKey(id: "test", base64: edition.publicKey))
        let library = Library.forTests(
            root: root, bundle: edition.folder, from: edition.folder, key: key, pause: .milliseconds(edition.pause))
        _ = try await library.open(isHiking: false)
        let maps = Maps(library, connection: Connection(from: edition.folder))
        await maps.follow()
        return (edition, library, maps)
    }

    private func wait(until isSo: () async -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if await isSo() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// Remembers of every request whether it may come over cellular.
    private final class NotingSource: AssetSource {
        private let source: FolderSource
        private let notes = Mutex<[Bool]>([])
        init(_ source: FolderSource) { self.source = source }

        /// Those since the last time.
        func onCellular() -> [Bool] {
            notes.withLock { notes in
                defer { notes = [] }
                return notes
            }
        }

        func index() async throws -> Data { try await source.index() }
        func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
            notes.withLock { $0.append(piece.onCellular) }
            try await source.get(piece, received: received)
        }
        func stop(except keys: Set<String>) async { await source.stop(except: keys) }
    }

    /// Both taps right after each other, also when the switch takes a moment to get to the library.
    @Test(arguments: [0, 50]) func aMapNeverGoesOnAsBeforeTheSwitch(delay: Int) async throws {
        let edition = try TestEdition()
        defer {
            edition.remove()
            reset()
        }
        let root = edition.folder.deletingLastPathComponent().appending(path: "Library", directoryHint: .isDirectory)
        let key = try #require(SigningKey(id: "test", base64: edition.publicKey))
        let store = LibraryStore(root: root, bundle: edition.folder, keys: [key])
        let source = NotingSource(FolderSource(folder: edition.folder, parts: store.parts, pause: .seconds(60)))
        let library = Library(store: store, quick: source, slow: source)
        _ = try await library.open(isHiking: false)
        let maps = Maps(library, connection: Connection(from: edition.folder)) {
            try? await Task.sleep(for: .milliseconds(delay))
        }
        await maps.follow()
        func row() -> RegionMap? { maps.regions.first { $0.id == TestEdition.straits } }
        for _ in 0..<5 {
            Maps.onlyOnWiFi.value = false
            maps.get(try #require(row()))
            #expect(try await wait { row()?.download == .running(received: 0) && row()?.usesCellular == true })
            maps.pause(try #require(row()))
            #expect(try await wait { row()?.download == .paused(received: 0) })
            #expect(source.onCellular().contains(true))

            let old = try #require(row())
            maps.set(onlyOnWiFi: true)
            maps.get(old)
            var sent: [Bool] = []
            #expect(
                try await wait {
                    sent += source.onCellular()
                    return !sent.isEmpty && row()?.download == .running(received: 0) && row()?.usesCellular == false
                })
            #expect(!sent.contains(true))
            maps.pause(try #require(row()))
            #expect(try await wait { row()?.download == .paused(received: 0) })
            _ = source.onCellular()
        }
        try await library.cancelMap(of: TestEdition.straits)
    }

    private func reset() { (Maps.onlyOnWiFi.value, Maps.keepsNew.value) = (true, true) }

    @Test func aNewerMapComesByItselfOnlyWhenWanted() async throws {
        let (edition, library, maps) = try await here()
        defer {
            edition.remove()
            reset()
        }
        // An older map, as anything else than what is published now.
        let old = edition.folder.deletingLastPathComponent().appending(path: "old")
        try Data("old".utf8).write(to: old)
        try await library.takeOver(basemap: old, terrain: old, as: TestEdition.northeast)
        #expect(await library.map(of: TestEdition.northeast)?.hasNewer == true)

        Maps.keepsNew.value = false
        await maps.renew()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await library.map(of: TestEdition.northeast)?.download == nil)

        Maps.keepsNew.value = true
        await maps.renew()
        #expect(try await wait { await library.map(of: TestEdition.northeast)?.hasNewer == false })
        // Nothing comes that wasn't here.
        #expect(await library.map(of: TestEdition.straits)?.files == nil)
        #expect(await library.map(of: TestEdition.straits)?.download == nil)
    }

    @Test func onlyWhoSaysSoUsesCellular() async throws {
        let (edition, library, maps) = try await here { $0.pause = 60_000 }
        defer {
            edition.remove()
            reset()
        }
        Maps.onlyOnWiFi.value = true
        let map = try #require(await library.map(of: TestEdition.straits))
        maps.get(map)
        #expect(try await wait { await library.map(of: map.id)?.download != nil })
        #expect(await library.map(of: map.id)?.usesCellular == false)
        #expect(try await wait { maps.regions.contains { $0.id == map.id && $0.download != nil } })
        // Also for the one on its way.
        maps.set(onlyOnWiFi: false)
        #expect(try await wait { await library.map(of: map.id)?.usesCellular == true })
        #expect(try await wait { maps.regions.contains { $0.id == map.id && $0.usesCellular } })
        maps.set(onlyOnWiFi: true)
        #expect(try await wait { await library.map(of: map.id)?.usesCellular == false })
    }

    @Test func aFailedMapAlsoKeepsToTheSwitch() async throws {
        let (edition, _, maps) = try await here()
        defer {
            edition.remove()
            reset()
        }
        func isFailed(onCellular: Bool) async throws -> Bool {
            try await wait {
                maps.regions.contains { map in
                    guard case .failed = map.download else { return false }
                    return map.id == TestEdition.straits && map.usesCellular == onCellular
                }
            }
        }
        // The server doesn't have it.
        for file in try FileManager.default.contentsOfDirectory(at: edition.folder, includingPropertiesForKeys: nil)
        where file.lastPathComponent.hasPrefix("terrain-\(TestEdition.straits)") {
            try FileManager.default.removeItem(at: file)
        }
        Maps.onlyOnWiFi.value = false
        maps.get(try #require(maps.regions.first { $0.id == TestEdition.straits }))
        #expect(try await isFailed(onCellular: true))
        maps.set(onlyOnWiFi: true)
        #expect(try await isFailed(onCellular: false))
    }

    /// Or it would go on over cellular although the switch says otherwise.
    @Test func aPausedMapAlsoKeepsToTheSwitch() async throws {
        let (edition, library, maps) = try await here { $0.pause = 60_000 }
        defer {
            edition.remove()
            reset()
        }
        func isOnScreen(_ isSo: (RegionMap) -> Bool) async throws -> Bool {
            try await wait { maps.regions.contains { $0.id == TestEdition.straits && isSo($0) } }
        }
        let map = try #require(await library.map(of: TestEdition.straits))
        Maps.onlyOnWiFi.value = false
        maps.get(map)
        #expect(try await isOnScreen { $0.download != nil && $0.usesCellular })
        maps.pause(map)
        #expect(try await isOnScreen { $0.download == .paused(received: 0) })
        maps.set(onlyOnWiFi: true)
        #expect(try await isOnScreen { !$0.usesCellular && $0.download == .paused(received: 0) })
        // "Use cellular now" is kept over a pause while nobody touches the switch.
        maps.get(map, onCellular: true)
        #expect(try await isOnScreen { $0.usesCellular && $0.download == .running(received: 0) })
        maps.pause(map)
        #expect(try await isOnScreen { $0.download == .paused(received: 0) })
        maps.get(try #require(maps.regions.first { $0.id == map.id }))
        #expect(try await isOnScreen { $0.usesCellular && $0.download == .running(received: 0) })
        // Nor does a row bring the old permission back that doesn't know of the switch yet.
        maps.pause(map)
        #expect(try await isOnScreen { $0.download == .paused(received: 0) })
        let old = try #require(maps.regions.first { $0.id == map.id })
        maps.set(onlyOnWiFi: true)
        #expect(try await isOnScreen { !$0.usesCellular })
        #expect(old.usesCellular)
        maps.get(old)
        #expect(try await isOnScreen { $0.download == .running(received: 0) })
        #expect(await library.map(of: map.id)?.usesCellular == false)
        try await library.cancelMap(of: map.id)
    }
}
