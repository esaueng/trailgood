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

    /// Only when it was found a moment ago and to within a few steps, such as to say where someone stands.
    var exactPlace: Coordinate? { found.accuracy <= 50 && found.at.timeIntervalSinceNow > -300 ? place : nil }

    /// Whether it is too early to start `hike`. Nil when the place is too rough or too old to tell.
    func isTooFar(from hike: Hike) -> Bool? {
        guard let place, found.at.timeIntervalSinceNow > -300 else { return nil }
        return hike.isTooFar(from: place, accuracy: found.accuracy)
    }

    static var isAllowed: Bool {
        #if DEBUG
            // A test can't take back what was allowed once.
            if ["withoutLocation", "locationDenied"].contains(where: UserDefaults.standard.bool) { return false }
        #endif
        return [.authorizedWhenInUse, .authorizedAlways].contains(CLLocationManager().authorizationStatus)
    }

    /// Finds the hiker once. The question whether the app may only comes up with `asking`.
    func look(asking: Bool = false) async {
        guard !isLooking, asking || Self.isAllowed else { return }
        #if DEBUG
            if UserDefaults.standard.bool(forKey: "locationDenied") {
                issue = .denied
                return
            }
        #endif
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
                let found = Coordinate(
                    latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                take(found, at: location.timestamp, accuracy: location.horizontalAccuracy)
                return
            }
        } catch {}
    }

    func take(_ found: Coordinate, at time: Date, accuracy: Double) {
        // Someone who hasn't moved changes nothing on screen.
        if found != place { place = found }
        self.found = (time, accuracy)
    }

    /// Waits until it is clear how far away `hike` is, but not for long: under trees it can take minutes.
    func look(for hike: Hike, asking: Bool = false) async {
        await look(asking: asking, for: 16) { self.isTooFar(from: hike) != nil }
    }

    /// Where the hiker stands right now, to within a few steps. Nil when that can't be found soon, and when the app may not know it any
    /// more: then a place from a moment ago doesn't count either.
    func lookExactly() async -> Coordinate? {
        guard Self.isAllowed else { return nil }
        func isNow() -> Bool { exactPlace != nil && found.at.timeIntervalSinceNow > -60 }
        await look(asking: false, for: 16, until: isNow)
        return Self.isAllowed && isNow() ? place : nil
    }

    /// Waits a moment for any place at all. A hike without a trail starts without one too.
    func lookBriefly(asking: Bool = false) async { await look(asking: asking, for: 6) { self.place != nil } }

    /// - Parameter most: Half seconds.
    private func look(asking: Bool, for most: Int, until isDone: () -> Bool) async {
        var search: Task<Void, Never>?
        defer { search?.cancel() }
        var waits = 0
        while !isDone(), waits < most, !Task.isCancelled {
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
