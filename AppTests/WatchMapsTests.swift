import Foundation
import Testing

@testable import TrailKit

/// The maps from close up on their way to the watch: the library that gets them, the rules of `MapSender`, and the shelf of the watch app
/// that checks them. Only the system in between is made up. `MapSenderTests` of TrailKit tries all the rules.
@MainActor
final class WatchMapsTests {
    private static let (northeast, straits) = (TestEdition.northeast, TestEdition.straits)
    private let published: TestEdition
    private let edition: Edition
    private let files: FakeFiles
    private let shelf: MapShelf
    private let toWatch: ToWatch
    private let wish: Setting<Bool>
    private var forMaps = ToWatch.ForMaps()

    init() async throws {
        let map = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../Packages/TrailKit/Tests/TrailKitTests/Map/Fixtures/around.pmtiles").standardized
        // Another one, as no two regions have the same.
        let other = try temporaryFolder().appending(path: "other.pmtiles")
        try (Data(contentsOf: map) + Data([0])).write(to: other)
        published = try TestEdition(watchMaps: [Self.northeast: map, Self.straits: other])
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        let root = published.folder.deletingLastPathComponent().appending(path: "Library", directoryHint: .isDirectory)
        let library = Library.forTests(root: root, bundle: published.folder, from: published.folder, key: key)
        edition = try await library.open(isHiking: false)
        files = try FakeFiles()
        shelf = MapShelf(folder: try temporaryFolder())
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        wish = Setting("watchMaps", in: defaults) { true }
        toWatch = ToWatch(files: files, maps: library, wantsMaps: wish) { OwnList() }
        toWatch.forMaps = { [weak self] in self?.forMaps ?? .init() }
    }

    isolated deinit { published.remove() }

    private var maps: [URL] { files.onTheWay.filter { $0.kind == .map }.map(\.file) }

    private func wait(at line: SourceLocation = #_sourceLocation, for done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(done(), sourceLocation: line)
    }

    /// As the watch app says it.
    private func say() async {
        files.context[HikeLink.maps] = await shelf.word(for: edition, isOn: wish.value).message
    }

    /// The system brings the map that was sent first to the watch.
    private func arrive() async throws {
        let index = try #require(files.onTheWay.firstIndex { $0.kind == .map })
        let (file, kind, id) = files.onTheWay.remove(at: index)
        let copy = try temporaryFolder().appending(path: "copy")
        try FileManager.default.copyItem(at: file, to: copy)
        try shelf.keep(copy, as: id)
        await toWatch.isDone(with: file, kind, hasFailed: false)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try await shelf.tidy(for: edition, isOn: wish.value))
        await say()
        await toWatch.look()
    }

    private var known: MapSender.State.Known? {
        if case .known(let known) = toWatch.maps.state { known } else { nil }
    }

    @Test func allOfThemGoOver() async throws {
        await say()
        // The server knows of this one, and of no other.
        forMaps.here = [Self.straits]
        await toWatch.offer(edition)
        #expect(known?.regions == 2 && known?.there == 0)
        try await wait { !self.maps.isEmpty }
        #expect(files.ids.first == edition.region(Self.straits)?.watch?.sha256)
        try await arrive()
        #expect(known?.there == 1)
        try await wait { !self.maps.isEmpty }
        try await arrive()
        #expect(known?.isWhole == true && shelf.files.count == 2 && files.sent == [.map, .map])
        for _ in 0..<3 { await toWatch.look() }
        #expect(files.sent.count == 2)
        // None stays on this iPhone.
        let left = try FileManager.default.contentsOfDirectory(atPath: #require(files.folder).path)
        #expect(!left.contains { $0.hasSuffix(".map") })
    }

    /// Such as new closures for a watch that is away.
    @Test func trailsAndRoutesGoFirst() async throws {
        let trails = try temporaryFolder().appending(path: "trails.parcel")
        files.onTheWay = [(trails, .edition, "7")]
        await say()
        await toWatch.offer(edition)
        try await Task.sleep(for: .milliseconds(300))
        #expect(maps.isEmpty)
        files.onTheWay = []
        await toWatch.isDone(with: trails, .edition, hasFailed: false)
        try await wait { !self.maps.isEmpty }
        // One that is on its way already makes room.
        files.onTheWay.append((trails, .own, "7"))
        await toWatch.look()
        #expect(maps.isEmpty && files.onTheWay.map(\.kind) == [.own])
        files.onTheWay = []
        await toWatch.isDone(with: trails, .own, hasFailed: false)
        #expect(!maps.isEmpty)
    }

    @Test func theyWaitForTheEndOfAHike() async throws {
        forMaps.pause = .hike
        await say()
        await toWatch.offer(edition)
        try await Task.sleep(for: .milliseconds(300))
        #expect(files.sent.isEmpty && toWatch.maps.pause == .hike)
        forMaps.pause = nil
        toWatch.lookAtMaps()
        try await wait { !self.maps.isEmpty }
        forMaps.pause = .hike
        toWatch.lookAtMaps()
        #expect(maps.isEmpty)
    }

    @Test func turnedOffNothingGoesOver() async throws {
        await say()
        await toWatch.offer(edition)
        try await wait { !self.maps.isEmpty }
        try await arrive()
        try await wait { !self.maps.isEmpty }
        toWatch.set(wantsMaps: false)
        #expect(maps.isEmpty && !wish.value)
        // What the watch has goes too, and until it says so it is still said to be there.
        #expect(known?.there == 1)
        #expect(try await shelf.tidy(for: edition, isOn: false))
        await say()
        await toWatch.look()
        #expect(known?.there == 0 && maps.isEmpty)
        toWatch.set(wantsMaps: true)
        await say()
        await toWatch.look()
        try await wait { !self.maps.isEmpty }
    }

    /// It doesn't know the kind, and would throw each of them away.
    @Test func anOlderWatchAppGetsNone() async throws {
        files.context = ["edition": edition.number, "files": [String]()]
        await toWatch.offer(edition)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!files.sent.contains(.map) && toWatch.maps.state == .unknown)
    }

    // MARK: What the settings say

    private func words(
        _ state: MapSender.State, isOn: Bool = true, pause: MapSender.Pause? = nil,
        _ connection: Connection.Kind = .wifi
    ) -> WatchMapWords { WatchMapWords(state, isOn: isOn, pause: pause, connection: connection) }

    private func some(_ there: Int, _ change: (inout MapSender.State.Known) -> Void = { _ in }) -> MapSender.State {
        var known = MapSender.State.Known(regions: 13, there: there, bytes: 104_000_000)
        change(&known)
        return .known(known)
    }

    @Test func saysHowItStands() {
        #expect(words(.unknown).value == "Not known yet" && words(.notPublished).value == "Not out yet")
        let all = words(some(13))
        #expect(all.value == "All of Michigan" && all.text == nil)
        #expect(all.wish.contains("104\u{00A0}MB") && all.wish.contains("Wi\u{2011}Fi"))
        #expect(words(some(5)).value == "5 of 13 regions" && words(some(5)).text?.contains("near") == true)
        #expect(words(some(0)).value == "None")
        #expect(words(some(13) { $0.older = 2 }).text?.hasPrefix("Newer") == true)
        #expect(words(.unknown).wish.contains("All of Michigan") && !words(.unknown).wish.contains("MB"))
    }

    @Test func saysWhatItWaitsFor() {
        for connection in [Connection.Kind.cellular, .none] {
            #expect(words(some(5), connection).text == "Waiting for Wi\u{2011}Fi")
            #expect(words(some(13), connection).text == nil)
        }
        #expect(words(some(5), pause: .hike, .none).text?.contains("after the hike") == true)
        #expect(words(some(5), pause: .lowPower).text?.contains("Low Power Mode") == true)
        // Nothing of that matters on a watch without room.
        let full = words(some(5) { $0.bytesToFree = 35_000_000 }, pause: .hike, .none)
        #expect(full.text?.contains("too full") == true && full.text?.contains("35\u{00A0}MB") == true)
        #expect(words(some(11) { $0.aside = 2 }).text?.contains("couldn’t open") == true)
        #expect(words(some(10) { $0.aside = 2 }).text?.contains("couldn’t open") == false)
        // Sent often enough, so nobody can say any more that they come.
        for (there, givenUp, which) in [(0, 13, "them"), (11, 2, "the rest"), (5, 2, "some")] {
            #expect(
                words(some(there) { $0.givenUp = givenUp }).text
                    == "This iPhone has sent \(which) 4 times. Your watch hasn’t said that it has them.")
        }
        #expect(words(some(13) { ($0.older, $0.givenUp) = (2, 2) }).text?.contains("sent the rest") == true)
        #expect(words(some(5) { ($0.givenUp, $0.bytesToFree) = (2, 1_000_000) }).text?.contains("too full") == true)
        // Turned off, only what is still there is left to say.
        #expect(words(some(5), isOn: false).text == "They go once your watch is near.")
        #expect(words(some(0), isOn: false).text == nil)
    }
}
