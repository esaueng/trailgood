import CoreGraphics
import Darwin
import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

/// What the full map takes, with the regions from close up: `TEST_RUNNER_MAPS_FROM=<folder>`. A simulator is as fast as its Mac,
/// so this says how the parts compare and how much memory they take, not how long a watch needs.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MAPS_FROM"] != nil))
struct MapMeasureTests {
    private static let size = CGSize(width: 208, height: 248)

    /// All that the app has in memory, MB.
    private var footprint: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    @Test func wayThroughDetroit() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let begin = footprint
        let clock = ContinuousClock()
        let trails = TrailsOnMap(edition)
        let outlines = await clock.measure { _ = await trails.outlines() }
        let studio = MapStudio(
            files: .ofTheApp(), trails: trails, names: edition.hikes.map(MapTrailName.init), scale: 2)
        let withLines = footprint
        print("MEASURED outlines \(outlines), \(withLines - begin) MB more")
        for zoom in [6.0, 9, 11.5, 12.5, 13.5, 14.5, 16] {
            var times: [Double] = []
            var seen = Set<MapPictureID>()
            var most = 0.0
            // 40 screens over the densest streets, a third of a screen each time.
            for step in 0..<40 {
                let world = MapCamera.world(at: zoom)
                let place = WorldPoint(Coordinate(latitude: 42.38, longitude: -83.1))
                let camera = MapCamera(
                    middle: WorldPoint(x: place.x + Double(step) * 80 / world, y: place.y), zoom: zoom)
                let ids = MapPictureID.covering(camera, step: MapPictureID.step(zoom), size: Self.size, margin: 24)
                if step.isMultiple(of: 10) { _ = await studio.getExact(for: ids) }
                for id in ids where seen.insert(id).inserted {
                    let time = await clock.measure { _ = await studio.picture(id) }
                    times.append(Double(time.components.attoseconds) / 1e15 + Double(time.components.seconds) * 1000)
                }
                most = max(most, footprint)
            }
            let average = times.reduce(0, +) / Double(times.count)
            // At 900 points a second, the fastest a push can be.
            let each = 900 / (Double(40 * 80) / Double(times.count))
            print(
                "MEASURED zoom \(zoom): \(times.count) pictures, average \(average) ms, worst \(times.max() ?? 0) ms,",
                "\(each) a second at the fastest, \(most - begin) MB at most")
            #expect(most - begin < 60)
        }
        print(
            "MEASURED at the end \(footprint - begin) MB, pictures \(await studio.bytes >> 20) MB, "
                + "lines \(await trails.bytes >> 20) MB, all of the app \(footprint) MB")
    }
}
