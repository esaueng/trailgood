import CoreLocation
import Observation
import TrailKit

/// Where the hiker is before a hike: for the nearest hikes, and to say how far away one is. One look at a time, and
/// it is never saved or sent anywhere.
@MainActor @Observable
final class Whereabouts {
    private(set) var place: Coordinate?
    /// Why there is no place, once the hiker has asked for one.
    private(set) var issue: HikeSession.Issue?
    private(set) var isLooking = false
    /// When and how exactly, m, `place` was found.
    private var found = (at: Date.distantPast, accuracy: Double.infinity)

    /// The least the hiker is away from `hike`, m, however rough the place is. Nil when it isn't known, or was too long
    /// ago to say that they aren't there.
    func leastDistance(to hike: Hike) -> Double? {
        guard let place, found.at.timeIntervalSinceNow > -300 else { return nil }
        return hike.distance(from: place) - found.accuracy
    }

    static var isAllowed: Bool {
        [.authorizedWhenInUse, .authorizedAlways].contains(CLLocationManager().authorizationStatus)
    }

    /// Finds the hiker once. The question whether the app may only comes up with `asking`.
    func look(asking: Bool = false) async {
        guard !isLooking, asking || Self.isAllowed else { return }
        isLooking = true
        defer { isLooking = false }
        let service = CLServiceSession(authorization: .whenInUse)
        defer { service.invalidate() }
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationRequestInProgress { continue }
                let problem = HikeSession.Issue(update)
                // A rough place is enough to find a hike.
                issue = problem == .approximate ? nil : problem
                if issue != nil { return }
                guard let location = update.location, location.horizontalAccuracy >= 0 else { continue }
                place = Coordinate(
                    latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                found = (location.timestamp, location.horizontalAccuracy)
                return
            }
        } catch {}
    }

    /// Waits until it is clear how far away `hike` is, but not for long: under trees it can take minutes.
    func look(for hike: Hike, asking: Bool = false) async {
        var search: Task<Void, Never>?
        defer { search?.cancel() }
        var waits = 0
        while leastDistance(to: hike) == nil, waits < 16, !Task.isCancelled {
            let status = CLLocationManager().authorizationStatus
            // The hiker takes as long as they like to answer.
            if status != .notDetermined || !asking { waits += 1 }
            guard Self.isAllowed || asking && status == .notDetermined else { return }
            if !isLooking { search = Task { await look(asking: asking) } }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Looks again every minute, for as long as the screen that asks is open.
    func keepLooking() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(60))
        }
    }
}
