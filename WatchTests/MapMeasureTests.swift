import CoreGraphics
import Darwin
import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

extension Region.Area {
    fileprivate var middle: Coordinate {
        Coordinate(latitude: (south + north) / 2, longitude: (west + east) / 2)
    }
}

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

    /// What is in use of that, MB. What was let go of can still be in the footprint, and hides what comes after it.
    private var used: Double {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Double(statistics.size_in_use) / 1_048_576
    }

    /// The files that the app itself would open.
    private nonisolated static func urls() -> [URL] {
        let regions = ProcessInfo.processInfo.environment["MAPS_FROM"].map { URL(filePath: $0) }
        return [regions, Bundle.main.url(forResource: "Map", withExtension: nil)].compactMap { $0 }
            .flatMap(MapFiles.files)
    }

    /// Every time the map opens after the app was ended.
    @Test func opensTheFiles() async throws {
        let begin = used
        var kept: [MapFiles] = []
        let clock = ContinuousClock()
        var times: [Double] = []
        for _ in 0..<20 {
            let maps = MapsOnWatch { Self.urls() }
            let time = await clock.measure { kept.append(await maps.files()) }
            times.append(Double(time.components.attoseconds) / 1e15 + Double(time.components.seconds) * 1000)
        }
        let each = (used - begin) / Double(kept.count)
        print(
            "MEASURED opening \(Self.urls().count) files: \(times.sorted()[times.count / 2]) ms, first \(times[0]) ms,",
            "\(each) MB in use each time")
    }

    /// One screen from close up in the middle of each region, one after the other, as nobody does it.
    @Test func allOfTheState() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let trails = TrailsOnMap(edition)
        _ = await trails.outlines()
        let studio = MapStudio(maps: MapsOnWatch { Self.urls() }, trails: trails, scale: 2)
        _ = await studio.open()
        let (begin, inUse) = (footprint, used)
        var most = 0.0
        var times: [Double] = []
        for region in edition.regions {
            let camera = MapCamera(middle: WorldPoint(region.area.middle), zoom: 13.5)
            let ids = MapPictureID.covering(camera, step: MapPictureID.step(13.5), size: Self.size, margin: 24)
            _ = await studio.getExact(for: ids)
            for id in ids {
                let time = await ContinuousClock().measure { _ = await studio.picture(id) }
                times.append(Double(time.components.attoseconds) / 1e15 + Double(time.components.seconds) * 1000)
            }
            most = max(most, footprint)
        }
        print(
            "MEASURED \(edition.regions.count) regions: \(times.count) pictures,",
            "average \(times.reduce(0, +) / Double(times.count)) ms, \(most - begin) MB at most,",
            "\(footprint - begin) MB at the end, \(used - inUse) MB in use")
        #expect(most - begin < 60)
    }

    @Test func wayThroughDetroit() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let (begin, inUse) = (footprint, used)
        let clock = ContinuousClock()
        let trails = TrailsOnMap(edition)
        let outlines = await clock.measure { _ = await trails.outlines() }
        let studio = MapStudio(maps: .ofTheApp, trails: trails, scale: 2)
        _ = await studio.open()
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
                + "lines \(await trails.bytes >> 20) MB, \(used - inUse) MB in use, all of the app \(footprint) MB")
    }
}
