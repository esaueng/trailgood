import Foundation
import WaterKit

@testable import TrailKit

/// Places are metres east and north of a point near Alpena.
func at(_ east: Double, _ north: Double) -> Coordinate {
    let metres = Geo.earthRadius * .pi / 180
    return Coordinate(latitude: 45 + north / metres, longitude: -83.5 + east / (metres * cos(45 * .pi / 180)))
}

func fix(_ t: Double, _ east: Double, _ north: Double, accuracy: Double = 5, speed: Double? = 1.4) -> GPSFix {
    let place = at(east, north)
    return GPSFix(
        t: t, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: accuracy, speed: speed)
}

func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func testHike(_ lines: [[Coordinate]] = [[at(0, 0), at(1000, 0)]]) -> Hike {
    Hike(
        id: "test", name: "Bell & <Falls>", place: "Alpena", shape: .oneWay, trailMiles: 0.6,
        access: .init(
            status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
        confidence: .unverified, issues: [], lines: lines)
}
