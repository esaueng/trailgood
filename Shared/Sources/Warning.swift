import TrailKit
import UserNotifications

/// Something to tell a hiker who isn't looking. How, is up to the `Announcer` of each device.
struct Warning {
    let event: HikeTracker.Event
    private let guidance: Guidance
    private let estimate: Estimate?
    private let hike: Hike

    /// - Parameter guidance: Without a way the hiker faces: nobody knows that when they read it.
    init(_ event: HikeTracker.Event, _ guidance: Guidance, _ estimate: Estimate?, on hike: Hike) {
        (self.event, self.guidance, self.estimate, self.hike) = (event, guidance, estimate, hike)
    }

    var isGoodNews: Bool { [.reachedTrail, .backOnTrail, .gpsBack, .backAtStart, .endOfRoute].contains(event) }
    var isClosure: Bool { event == .nearClosed || event == .onClosed }

    /// Nil for what isn't worth a notification.
    var notification: UNNotificationRequest? {
        let band = BandText(guidance, estimate)
        let content = UNMutableNotificationContent()
        switch (event, guidance.now) {
        case (.reachedTrail, _), (.backOnTrail, _), (.gpsBack, _): return nil
        case (.nearClosed, .closedAhead), (.offTrail, _), (.onClosed, _), (.driving, _), (.gpsLost, _),
            (.backAtStart, _),
            (.offRoute, _), (.endOfRoute, _):
            content.title = band.title
            content.body = band.line ?? hike.name
        case (.nearClosed, _):
            content.title = "Closed part nearby"
            content.body = BandText.nearby(guidance) ?? hike.name
        }
        content.sound = .default
        // A new warning replaces the last, but only one about a closed trail replaces another.
        return UNNotificationRequest(identifier: isClosure ? "closure" : "hike", content: content, trigger: nil)
    }
}
