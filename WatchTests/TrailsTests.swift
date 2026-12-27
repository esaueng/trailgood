import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

struct TrailsTests {
    /// The files are those of the pack: `openTrails` compares them with the sums in its manifest.
    @Test func theAppHasTheTrailsOfThePack() throws {
        let folder = try #require(Bundle.main.resourceURL).appending(path: "Trails", directoryHint: .isDirectory)
        let pack = try OfflinePack.openTrails(in: folder)
        #expect(pack.hikes.count > 20)
        #expect(pack.hikes.contains { $0.access.status == .closed })
        #expect(pack.attribution.contains("OpenStreetMap"))
    }
}
