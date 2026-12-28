import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct AllHikesTests {
    private let store: HikeStore
    private let folder: URL
    private let detroit: Calendar

    init() throws {
        store = HikeStore(root: try temporaryFolder())
        folder = try temporaryFolder().appending(path: "Files")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Detroit"))
        detroit = calendar
    }

    /// Evening of December 20, 2026 in Detroit, and the next day in Greenwich.
    private let evening = Date(timestamp: "2026-12-21T01:00:00Z")!.timeIntervalSince1970

    @discardableResult
    private func save(at start: Double, fixes: Int = 20, isDone: Bool = true, name: String? = nil) throws
        -> HikeRecording
    {
        var hike = HikeRecording(hike: testHike(), startedAt: start)
        if let name { hike.hikeName = name }
        if isDone { hike.endedAt = start + 100 }
        try store.save(hike)
        guard fixes > 0 else { return hike }
        let writer = try store.writer(for: hike)
        for t in 0..<fixes {
            let place = at(Double(t), 0)
            writer.append(
                RawFormat.GPSLine(ts: start + Double(t), lat: place.latitude, lon: place.longitude, hacc: 5, spd: 1))
        }
        #expect(writer.flushAndWait())
        return hike
    }

    // MARK: Files

    @Test func eachHikeHasAFileWithNameLineAndTimes() throws {
        let hike = try save(at: evening)
        let empty = try save(at: evening - 1000, fixes: 0)
        try save(at: evening + 1000, isDone: false)
        let export = try store.export(to: folder, calendar: detroit)
        #expect(export.withoutLine == [empty] && export.failed.isEmpty)
        #expect(export.files.map(\.lastPathComponent) == ["2026-12-20 \(hike.hikeName).gpx"])
        let xml = try String(contentsOf: export.files[0], encoding: .utf8)
        #expect(xml == HikeGPX.string(name: hike.hikeName, fixes: try store.track(of: hike)))
        #expect(
            xml.contains("<name>\(HikeGPX.escape(hike.hikeName))</name>")
                && xml.contains("<time>2026-12-21T01:00:00Z</time>"))
        #expect(xml.components(separatedBy: "<trkpt").count == 21)
    }

    @Test func noFileTakesThePlaceOfAnother() throws {
        for (start, name) in [(0.0, "Bell: up/down"), (200, "bell- up-down"), (400, "Bell: up/down")] {
            try save(at: evening + start, name: name)
        }
        try save(at: evening, name: String(repeating: "🥾", count: 200))
        let files = try store.export(to: folder, calendar: detroit).files
        #expect(files.count == 4 && Set(files.map { $0.lastPathComponent.lowercased() }).count == 4)
        #expect(files[0].lastPathComponent == "2026-12-20 Bell- up-down.gpx")
        #expect(files[1].lastPathComponent == "2026-12-20 bell- up-down 2.gpx")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
    }

    @Test func oneThatCannotBeReadIsSaid() throws {
        let good = try save(at: evening)
        let bad = try save(at: evening + 200)
        try Data("nothing zipped".utf8).write(to: store.folder(of: bad).appending(path: "gps.ndjson.gz"))
        let export = try store.export(to: folder, calendar: detroit)
        #expect(export.files.count == 1 && (export.failed + export.withoutLine).map(\.id) == [bad.id])
        #expect(try String(contentsOf: export.files[0], encoding: .utf8).contains(HikeGPX.escape(good.hikeName)))
    }

    // MARK: Deleting

    @Test func deletesAllButTheOneUnderWay() throws {
        let gone = [try save(at: 0), try save(at: 1000)]
        let underWay = try save(at: 2000, isDone: false)
        let damaged = try save(at: 3000)
        try Data("?".utf8).write(to: store.folder(of: damaged).appending(path: "hike.json"))
        // Cut off on its way from the watch, which sends it again.
        let coming = store.root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: coming, withIntermediateDirectories: true)
        let result = store.deleteAll()
        #expect(Set(result.gone) == Set((gone + [damaged]).map(\.id)) && result.left.isEmpty)
        #expect(store.all() == [underWay] && FileManager.default.fileExists(atPath: coming.path))
    }

    @Test func whatIsKeptStaysWhateverIsWrongWithIt() throws {
        let damaged = try save(at: 0)
        try Data("?".utf8).write(to: store.folder(of: damaged).appending(path: "hike.json"))
        #expect(store.deleteAll(except: [damaged.id]).gone.isEmpty && store.hasFolder(damaged.id))
    }

    @Test func oneThatCannotBeDeletedIsSaid() throws {
        let stuck = try save(at: 0)
        let folder = store.folder(of: stuck).path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        let result = store.deleteAll()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        #expect(result.gone.isEmpty && result.left == [stuck.id])
        #expect(store.deleteAll().gone == [stuck.id])
    }

    /// The watch sends a hike again until it knows that it has arrived.
    @Test func aDeletedOneDoesNotComeBackFromTheWatch() throws {
        let hike = try save(at: 0)
        let parcel = try store.parcel(of: hike)
        let phone = HikeStore(root: try temporaryFolder())
        try phone.receive(parcel)
        #expect(phone.deleteAll().gone == [hike.id])
        try phone.receive(parcel)
        #expect(phone.all().isEmpty)
    }
}
