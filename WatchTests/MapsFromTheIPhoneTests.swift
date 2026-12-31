import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailGoodWatch
@testable import TrailKit

/// The maps from close up, as the iPhone hands them over, with a stand-in for WatchConnectivity. `MapShelfTests` of TrailKit tries all
/// that can go wrong with a file.
@MainActor
final class MapsFromTheIPhoneTests {
    private final class Link: PhoneLink {
        var isActive = true
        let isNear = true
        let onTheWay: Set<UUID> = []
        private(set) var said: WatchWord?
        var told: [[String: String]] = []

        func send(_ file: URL, of hike: UUID) {}
        func takeBack(_ hike: UUID) {}
        func tell(_ message: [String: String]) { told.append(message) }
        func wake(at time: Date) {}
        func say(_ word: WatchWord) -> Bool {
            said = word
            return true
        }
    }

    private static let region = TestEdition.northeast
    private let published: TestEdition
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let link = Link()
    private let shelf: MapShelf
    private let model: WatchModel
    private let hash: String

    init() throws {
        published = try TestEdition(watchMaps: [Self.region: MapDrawingTests.file])
        shelf = MapShelf(
            folder: root.appending(path: "Maps"),
            notes: StepNotes(folder: root.appending(path: "Steps"), build: "test"))
        model = try Self.opened(published, root, shelf, link)
        model.sender.wantsMaps.value = true
        hash = SHA256.hash(data: try Data(contentsOf: MapDrawingTests.file)).map { String(format: "%02x", $0) }
            .joined()
    }

    private static func opened(
        _ published: TestEdition, _ root: URL, _ shelf: MapShelf, _ link: Link
    ) throws -> WatchModel {
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        return WatchModel(
            root: root.appending(path: "Hikes"),
            library: .onWatch(root: root.appending(path: "Trails"), bundle: published.inApp, key: key),
            own: OwnListStore(root: root.appending(path: "Own")), maps: shelf, link: link, wire: NoPhone())
    }

    /// Once more, as after a crash.
    private func opened() throws -> WatchModel { try Self.opened(published, root, shelf, link) }

    isolated deinit {
        try? FileManager.default.removeItem(at: root)
        published.remove()
    }

    /// As the system has it: gone once the app has returned.
    private func comes(_ change: (inout Data) -> Void = { _ in }, as name: String? = nil) throws -> Bool {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        var data = try Data(contentsOf: MapDrawingTests.file)
        change(&data)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return model.sender.keep(file, [HikeLink.map: name ?? hash])
    }

    private func wait(at line: SourceLocation = #_sourceLocation, for done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(done(), sourceLocation: line)
    }

    private var unread: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Maps/new").path)) ?? []).count
    }

    @Test func aMapOfTheIPhoneIsUsedAndSaid() async throws {
        await model.open()
        await model.takeTrails()
        #expect(link.said?.maps?.wants == [hash] && link.said?.maps?.has == [:])
        // The iPhone reads just that.
        let context = try #require(link.said?.context)
        #expect(MapWord(message: context[HikeLink.maps] as? [String: Any]) == link.said?.maps)

        let changes = model.mapTrails.changes
        #expect(try comes())
        await model.takeTrails()
        try await wait { self.link.said?.maps?.has == [Self.region: self.hash] }
        // The watch can say so a moment before it is done with the map. The iPhone hears it at once.
        try await wait { self.link.told == [[HikeLink.maps: "taken"]] }
        #expect(link.said?.maps?.wants == [] && shelf.files.count == 1 && unread == 0)
        // An open map looks for it, once.
        #expect(model.mapTrails.changes == changes + 1)
        // Those of a folder come first.
        guard ProcessInfo.processInfo.environment["MAPS_FROM"] == nil else { return }
        let files = await MapsOnWatch(shelf).files()
        #expect(files.file(for: MapTileID(zoom: 13, at: MapDrawingTests.falls)) == shelf.files.first)
    }

    /// That it came from the iPhone is no reason to trust it.
    @Test func aMapThatNobodySignedIsLeftOut() async throws {
        await model.open()
        #expect(try comes { $0[$0.count / 2] ^= 1 })
        #expect(try comes({ $0 = $0.prefix($0.count / 2) }))
        await model.takeTrails()
        try await wait { self.unread == 0 }
        #expect(shelf.files.isEmpty && link.said?.maps?.wants == [hash] && link.told.isEmpty)
        #expect(model.mapTrails.changes == 0)
    }

    /// It only lies there until the hike has ended.
    @Test func nothingIsDoneWithItDuringAHike() async throws {
        await model.open()
        guard case .ready(let edition) = model.state else { return #expect(Bool(false)) }
        let start = Date.now.timeIntervalSince1970 - 700
        let written =
            #"{"id": "\#(UUID())", "hikeID": "cedar-run-nature-trail", "hikeName": "Cedar", "startedAt": \#(start), "edition": \#(edition.number)}"#
        let recording = try JSONDecoder().decode(HikeRecording.self, from: Data(written.utf8))
        try HikeStore(root: root.appending(path: "Hikes")).save(recording)
        // The hike goes on after a crash.
        let model = try opened()
        await model.open()
        #expect(model.session != nil)
        #expect(try comes())
        await model.takeTrails()
        try await Task.sleep(for: .milliseconds(500))
        #expect(shelf.files.isEmpty && unread == 1 && model.mapTrails.changes == 0)

        model.end()
        try await wait { !self.link.told.isEmpty }
        #expect(link.said?.maps?.has == [Self.region: hash] && unread == 0 && model.mapTrails.changes == 1)
        model.discard()
    }

    @Test func theSwitchOnTheIPhoneTakesThemAwayAndBringsThemBack() async throws {
        await model.open()
        #expect(try comes())
        await model.takeTrails()
        try await wait { self.link.said?.maps?.has.count == 1 }
        // As it comes over, and beside everything else.
        let off = HikeLink.Word(units: Units.choice.value, maps: false)
        #expect(HikeLink.Word(off.context) == off)
        model.sender.take(off)
        try await wait { self.link.said?.maps == MapWord(room: self.link.said?.maps?.room ?? 0, app: "test") }
        try await wait { self.model.mapTrails.changes >= 2 }
        #expect(shelf.files.isEmpty && model.mapTrails.changes == 2)
        // One that was under way.
        #expect(try comes())
        await model.takeTrails()
        try await wait { self.unread == 0 }
        #expect(shelf.files.isEmpty)
        // An older iPhone app says nothing of it.
        model.sender.take(HikeLink.Word(units: Units.choice.value))
        #expect(!model.sender.wantsMaps.value)
        model.sender.take(HikeLink.Word(maps: true))
        try await wait { self.link.said?.maps?.wants == [self.hash] }
    }

    /// A map that has stopped the app while it was drawn isn't opened any more, and the one in the app is.
    @Test func aMapThatStopsTheAppIsLeftOut() async throws {
        await model.open()
        #expect(try comes())
        await model.takeTrails()
        try await wait { self.link.said?.maps?.has.count == 1 }
        let folder = root.appending(path: "Steps")
        func openedAgain() -> StepNotes { StepNotes(folder: folder, build: "test") }
        // It never ends.
        let maps = MapsOnWatch(MapShelf(folder: shelf.folder, notes: openedAgain()))
        let file = try #require(shelf.files.first)
        #expect(maps.begin(drawing: file) != nil)
        let notes = openedAgain()
        let left = MapShelf(folder: shelf.folder, notes: notes)
        #expect(left.files.isEmpty && AsideWord(notes.aside).maps == [hash])
        let files = await MapsOnWatch(left).files()
        #expect(
            files.file(for: MapTileID(zoom: 13, at: MapDrawingTests.falls))?.path.hasPrefix(shelf.folder.path) != true)
    }
}

/// The map of the land while files come and go.
@MainActor
struct MapsThatComeWhileTheMapIsOpenTests {
    /// What is there, and what was noted.
    private final class Files: Sendable {
        private let state = Mutex((all: [URL](), noted: [URL](), asked: 0))
        var all: [URL] {
            get {
                state.withLock {
                    $0.asked += 1
                    return $0.all
                }
            }
            set { state.withLock { $0.all = newValue } }
        }
        var noted: [URL] { state.withLock(\.noted) }
        var asked: Int { state.withLock(\.asked) }
        func note(_ file: URL) { state.withLock { $0.noted.append(file) } }
    }

    private func colors(_ engine: MapEngine) throws -> Int {
        try engine.pictures.map { Set(try pixels($0.image).map { [$0.red, $0.green, $0.blue] }).count }.max() ?? 0
    }

    private func wait(at line: SourceLocation = #_sourceLocation, for done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(done(), sourceLocation: line)
    }

    @Test func theMapGetsBetterWhereItIs() async throws {
        let files = Files()
        let maps = MapsOnWatch(
            note: {
                files.note($0)
                return nil
            }, { files.all })
        let keeper = MapTrailsKeeper(maps)
        let edition = try await Library.inTheApp().open(isHiking: false)
        let camera = MapCamera(middle: MapDrawingTests.falls, zoom: 13)
        let engine = MapEngine(
            keeper.studio(for: edition, scale: 2), camera: camera, size: MapDrawingTests.size, scale: 2)
        engine.isSeen = true
        func isDone(_ land: Int) -> Bool {
            !engine.pictures.isEmpty && engine.pictures.allSatisfy { $0.land == land && !$0.isRough }
        }
        try await wait { isDone(1) }
        let (plain, start) = (try colors(engine), engine.camera)
        #expect(files.noted.isEmpty)

        files.all = [MapDrawingTests.file]
        engine.renewLand()
        try await wait { isDone(2) }
        let better = try colors(engine)
        #expect(better > plain, "\(better) \(plain) \(engine.pictures.map(\.id)) \(engine.pictures.map(\.land))")
        #expect(engine.camera == start)
        // Only the first drawing of a square is noted.
        let noted = files.noted.count
        #expect(noted > 0 && Set(files.noted) == [MapDrawingTests.file])

        // Nobody looks: nothing is read until somebody does.
        engine.isSeen = false
        files.all = []
        let asked = files.asked
        engine.renewLand()
        try await Task.sleep(for: .milliseconds(200))
        #expect(files.asked == asked)
        engine.isSeen = true
        try await wait { isDone(3) }
        #expect(try colors(engine) == plain && files.noted.count == noted)
    }
}
