import Foundation
import Testing

@testable import TrailKit

/// The pack from `scripts/get-pack.sh`. It is not in git, so these tests are skipped without it.
private let packURL = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../../Pack/northeast-michigan.zip").standardizedFileURL

@Suite(.enabled(if: FileManager.default.fileExists(atPath: packURL.path), "run scripts/get-pack.sh first"))
struct OfflinePackTests {
    @Test func unpacksOnceAndRemovesOldPacks() throws {
        let root = try temporaryFolder()
        let old = root.appending(path: "old", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let pack = try OfflinePack.install(zip: packURL, in: root)
        #expect(!pack.hikes.isEmpty)
        #expect(pack.attribution.contains("OpenStreetMap"))
        #expect(!FileManager.default.fileExists(atPath: old.path))

        let map = pack.folder.appending(path: "basemap.pmtiles")
        #expect(try Data(contentsOf: map, options: .mappedIfSafe).prefix(7) == Data("PMTiles".utf8))
        let before = try map.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        _ = try OfflinePack.install(zip: packURL, in: root)
        #expect(try map.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == before)
    }

    @Test func refusesADamagedPackAndLeavesNothingBehind() throws {
        let root = try temporaryFolder()
        var bytes = try Data(contentsOf: packURL)
        bytes[bytes.count / 2] ^= 0xFF
        let bad = root.appending(path: "bad.zip")
        try bytes.write(to: bad)
        let packs = root.appending(path: "Packs", directoryHint: .isDirectory)
        #expect(throws: OfflinePack.Problem.self) { try OfflinePack.install(zip: bad, in: packs) }
        let left = try FileManager.default.contentsOfDirectory(atPath: packs.path)
        #expect(left.allSatisfy { $0.hasSuffix(".part") })
        #expect(try OfflinePack.install(zip: packURL, in: packs).hikes.count > 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: packs.path).count == 1)
    }

    /// The app joins the lines itself, so it must agree with what TrailGood Data worked out in Python.
    @Test func everyHikeMatchesTheDataProject() throws {
        let hikes = try OfflinePack.install(zip: packURL, in: temporaryFolder()).hikes
        for hike in hikes {
            let graph = TrailGraph(lines: hike.lines)
            let miles = graph.length / 1609.344
            #expect(abs(miles - hike.trailMiles) <= max(0.02, hike.trailMiles * 0.005), "\(hike.id): \(miles)")
            let start = graph.origin(at: try #require(graph.nearest(to: hike.lines[0][0])))
            let isWhole = start.toNode.allSatisfy(\.isFinite)
            #expect(isWhole == (hike.shape != .disconnected), "\(hike.id)")
        }
    }
}
