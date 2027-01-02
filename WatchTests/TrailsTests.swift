import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

extension Library {
    static var bundled: URL? { Bundle.main.url(forResource: "Trails", withExtension: nil) }

    /// The trails in the app, with a folder of its own for newer ones.
    static func inTheApp(root: URL) -> Library { onWatch(root: root, bundle: bundled) }

    /// Read the bundled edition. Its files are in the app bundle and the library's scratch directory is empty.
    static func bundledEdition() async throws -> Edition {
        let directory = TestFolder()
        defer { directory.remove() }
        return try await inTheApp(root: directory.url).open(isHiking: false)
    }
}

func hikeInTheApp(_ id: Hike.ID, withHeights: Bool = false) async throws -> Hike {
    try #require(try await Library.bundledEdition().hike(id, withHeights: withHeights))
}

struct TrailsTests {
    /// The same edition as in the iPhone app, signed with the key of the published ones, and no map with it.
    @Test func theAppHasTheTrailsOfAllMichigan() async throws {
        let edition = try await Library.bundledEdition()
        #expect(edition.hikes.count > 2500 && edition.regions.count == 13 && edition.overview == nil)
        #expect(edition.hikes.contains { $0.access.status == .closed })
        #expect(edition.attribution.contains("OpenStreetMap"))
        let files = try FileManager.default.contentsOfDirectory(atPath: #require(Library.bundled).path)
        #expect(!files.contains { $0.hasPrefix("overview") || $0.hasSuffix(".pmtiles") })
    }
}

/// Newer trails and closures from the iPhone, with a stand-in for WatchConnectivity. `EditionTransferTests` of TrailKit
/// tries all that can go wrong with a file.
@MainActor
final class TrailsFromTheIPhoneTests {
    /// The watch as the iPhone sees it, and the iPhone as the watch does.
    private final class Link: PhoneLink, WatchEnd {
        var isActive = true
        let isNear = true
        let onTheWay: Set<UUID> = []
        private var said: WatchWord?
        var word: EditionWord? { said?.trails }
        var aside: AsideWord { said?.aside ?? AsideWord([]) }
        var folder: URL?
        var parcels: [URL] = []

        func send(_ file: URL, of hike: UUID) {}
        func takeBack(_ hike: UUID) {}
        func tell(_ message: [String: String]) {}
        func wake(at time: Date) {}
        func say(_ word: WatchWord) -> Bool {
            if isActive { said = word }
            return isActive
        }
        func send(_ parcel: URL, of edition: Int) { parcels.append(parcel) }
        func takeBack() { parcels = [] }
    }

    /// The closures in it are newer than those in the app.
    private let published: TestEdition
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let link = Link()
    private let library: Library
    private let model: WatchModel

    init() throws {
        published = try TestEdition(daysOld: 0, daysOldInApp: 10)
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        library = .onWatch(root: root.appending(path: "Trails"), bundle: published.inApp, key: key)
        model = WatchModel(root: root.appending(path: "Hikes"), library: library, link: link, wire: NoPhone())
        link.folder = root.appending(path: "OnTheIPhone")
        try FileManager.default.createDirectory(
            at: root.appending(path: "OnTheIPhone"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private var edition: Edition? { if case .ready(let edition) = model.state { edition } else { nil } }

    /// What the iPhone sends after it has got the newest edition itself.
    private func parcel() async throws -> URL {
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        let phone = Library.onWatch(root: root.appending(path: "Phone"), bundle: published.folder, key: key)
        await EditionSender(link: link).offer(try await phone.open(isHiking: false))
        return try #require(link.parcels.first)
    }

    private func cutOffHike(on edition: Int) throws {
        let start = Date.now.timeIntervalSince1970 - 700
        let written =
            #"{"id": "\#(UUID())", "hikeID": "cedar-run-nature-trail", "hikeName": "Cedar", "startedAt": \#(start), "edition": \#(edition)}"#
        let recording = try JSONDecoder().decode(HikeRecording.self, from: Data(written.utf8))
        try HikeStore(root: root.appending(path: "Hikes")).save(recording)
    }

    @Test func newerClosuresTakeThePlaceOfTheOldOnes() async throws {
        await model.open()
        let before = try #require(edition)
        #expect(before.closureAge(at: .now).isOld && link.word?.edition == before.number)
        try library.keep(parcel: await parcel())
        await model.takeTrails()
        let after = try #require(edition)
        #expect(after.number == before.number + 1 && !after.closureAge(at: .now).isOld)
        #expect(link.word?.edition == after.number)
        // The places follow, as their trails have closures too.
        let hikes = model.places.values.joined().flatMap(\.hikes)
        #expect(hikes.count == after.hikes.count && hikes.allSatisfy { $0 == after.outline($0.id) })
        #expect(NoticeText(try #require(after.outline("cedar-run-nature-trail"))).title == "No closure listed")
    }

    /// While the list is moved its rows are still those of before, and so are their small maps. Those of now get another key, or the
    /// closed part would go on looking open.
    @Test func theSmallMapOfARowHasTheClosuresOfItsOwnEdition() async throws {
        let id = "cedar-run-nature-trail"
        let newer = try TestEdition(daysOld: 0, daysOldInApp: 3, closedSince: [id])
        defer { newer.remove() }
        let key = try #require(SigningKey(id: "test", base64: newer.publicKey))
        let library = Library.onWatch(root: root.appending(path: "Closed"), bundle: newer.inApp, key: key)
        let model = WatchModel(root: root.appending(path: "Hikes"), library: library, link: link, wire: NoPhone())
        await model.open()
        await model.sortTrails(from: Coordinate(latitude: 45.1076, longitude: -84.3819))
        let old = model.nearby
        var list = NearbyList(old.hikes, from: old.place, of: old.edition)
        func row() throws -> RowMap.Subject {
            RowMap.Subject(try #require(list.hikes.first { $0.id == id }).hike, in: list.edition)
        }
        let before = try row()
        #expect(!before.isClosed)

        let phone = Library.onWatch(root: root.appending(path: "Phone"), bundle: newer.folder, key: key)
        await EditionSender(link: link).offer(try await phone.open(isHiking: false))
        try library.keep(parcel: try #require(link.parcels.first))
        await model.takeTrails()
        let new = model.nearby
        #expect(new.edition == old.edition + 1 && model.placesEdition == new.edition)
        list.renew(new.hikes, from: new.place, of: new.edition, at: .moving)
        #expect(try row().key == before.key && !row().isClosed)
        list.settle(at: .furtherDown)
        #expect(try row().key != before.key && row().isClosed)
    }

    /// watchOS can hand it over before the trails are open.
    @Test func whatCameBeforeTheAppWasOpenIsUsed() async throws {
        await model.open()
        let before = try #require(edition?.number)
        let again = WatchModel(root: root.appending(path: "Hikes"), library: library, link: link, wire: NoPhone())
        try library.keep(parcel: await parcel())
        await again.open()
        guard case .ready(let now) = again.state else { return #expect(Bool(false)) }
        #expect(now.number == before + 1)
    }

    @Test func nothingChangesDuringAHike() async throws {
        await model.open()
        let file = try await parcel()
        let before = try #require(edition?.number)
        // The hike goes on after a crash.
        try cutOffHike(on: before)
        let other = Library.onWatch(
            root: root.appending(path: "Trails"), bundle: published.inApp,
            key: try #require(SigningKey(id: "test", base64: published.publicKey)))
        let model = WatchModel(root: root.appending(path: "Hikes"), library: other, link: link, wire: NoPhone())
        await model.open()
        #expect(model.session != nil && model.forgotten == nil)
        try other.keep(parcel: file)
        await model.takeTrails()
        guard case .ready(let during) = model.state else { return #expect(Bool(false)) }
        #expect(during.number == before && link.word?.edition == before)

        // Once it has ended they are used, while what was saved is still on screen.
        model.end()
        for _ in 0..<100 where link.word?.edition == before { try await Task.sleep(for: .milliseconds(50)) }
        guard case .ready(let after) = model.state else { return #expect(Bool(false)) }
        #expect(after.number == before + 1 && model.session?.isSaved == true && link.word?.edition == before + 1)
        // What was walked on keeps what was known of it.
        #expect(model.session?.hike.oldClosures() != nil)
        model.discard()
    }

    @Test func aDamagedFileChangesNothing() async throws {
        await model.open()
        let (file, before) = (try await parcel(), edition?.number)
        var data = try Data(contentsOf: file)
        data[data.count / 2] ^= 1
        try data.write(to: file)
        try library.keep(parcel: file)
        await model.takeTrails()
        #expect(edition?.number == before && link.word?.edition == before && model.problem == nil)
    }

    /// The closures changed between the look at a trail and the tap on its button.
    @Test func aHikeWithOtherClosuresThanSeenDoesNotStart() async throws {
        await model.open()
        let outline = try #require(edition?.outline("cedar-run-nature-trail"))
        var seen = outline
        seen.sections = try #require(edition?.outline("high-country-pathway")).sections
        #expect(!seen.sections.isEmpty)
        await model.begin(seen)
        #expect(model.session == nil && model.problem?.contains("have just changed") == true)
        // Nothing is held back by that.
        try library.keep(parcel: await parcel())
        await model.takeTrails()
        #expect(edition?.closureAge(at: .now).isOld == false)
    }

    /// The system wasn't ready for the word before the hike, and is in the middle of it. The iPhone would send newer trails.
    @Test func nothingIsAskedForDuringAHike() async throws {
        link.isActive = false
        await model.open()
        await model.begin(try #require(edition?.outline("cedar-run-nature-trail")))
        #expect(model.session != nil && model.problem == nil)
        #expect(HikeStore(root: root.appending(path: "Hikes")).all().first?.edition == edition?.number)
        link.isActive = true
        model.sender.send()
        await model.takeTrails()
        #expect(link.word == nil)
        // After it the watch says what it has then.
        model.discard()
        for _ in 0..<100 where link.word == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(link.word?.edition == edition?.number)
    }

    /// The word waits until the system is ready for it.
    @Test func theIPhoneLearnsWhatTheWatchHas() async throws {
        link.isActive = false
        await model.open()
        #expect(link.word == nil)
        link.isActive = true
        model.sender.send()
        #expect(link.word?.edition == edition?.number && link.word?.files.count == 16)
    }
}
