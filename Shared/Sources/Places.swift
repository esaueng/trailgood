import CoreLocation
import TrailKit
import WaterKit

/// What Core Location says about where the hiker is.
struct PlaceUpdate: Sendable {
    var line: RawFormat.GPSLine?
    var issue: HikeSession.Issue?
    /// The device isn't moving, so no more places come for now.
    var isStill = false
}

/// Where the places of a hike come from: Core Location, or a stand-in for tests.
@MainActor
protocol PlaceSource: AnyObject {
    func start(_ onUpdate: @escaping (PlaceUpdate) -> Void)
    func stop()
}

/// The location handling follows MadeGood's `VoyageRecorder` and `LocationSource`.
@MainActor
final class SystemPlaces: PlaceSource {
    private var updates: Task<Void, Never>?
    private var service: CLServiceSession?
    private var background: CLBackgroundActivitySession?

    func start(_ onUpdate: @escaping (PlaceUpdate) -> Void) {
        stop()
        service = CLServiceSession(authorization: .whenInUse)
        // Keeps fixes coming with the screen off.
        background = CLBackgroundActivitySession()
        updates = Task {
            // The stream can end, for example when permission changes, so ask again until the hike ends.
            while !Task.isCancelled {
                do {
                    for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                        guard !Task.isCancelled else { return }
                        onUpdate(
                            PlaceUpdate(
                                line: update.location.flatMap(Self.line), issue: HikeSession.Issue(update),
                                isStill: update.stationary))
                    }
                } catch {}
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        updates?.cancel()
        background?.invalidate()
        service?.invalidate()
        (updates, background, service) = (nil, nil, nil)
    }

    /// From MadeGood's `LocationSource.line(for:)`. Core Location reports invalid values as negative
    /// numbers; they are left out.
    private static func line(for location: CLLocation) -> RawFormat.GPSLine? {
        guard location.horizontalAccuracy >= 0 else { return nil }
        func valid(_ value: Double) -> Double? { value >= 0 && value.isFinite ? value : nil }
        let hasAltitude = location.verticalAccuracy > 0
        return RawFormat.GPSLine(
            ts: location.timestamp.timeIntervalSince1970, lat: location.coordinate.latitude,
            lon: location.coordinate.longitude, alt: hasAltitude ? location.altitude : nil,
            hacc: location.horizontalAccuracy, vacc: hasAltitude ? location.verticalAccuracy : nil,
            spd: valid(location.speed), spdacc: valid(location.speedAccuracy), crs: valid(location.course),
            crsacc: valid(location.courseAccuracy))
    }
}
