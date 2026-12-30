import CoreLocation
import HealthKit
import TrailKit
import UIKit
import UserNotifications
import WatchConnectivity

/// The way to the watch, for a hike that is on both.
@MainActor
final class WatchWire: HikeWire {
    private let health = HKHealthStore()

    var isReady: Bool { !WCSession.isSupported() || WCSession.default.activationState == .activated }
    var isReachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isReachable
    }

    /// An older watch app takes no notice. The system says on a queue of its own that a word was lost, and
    /// `HikePair` sees that by itself.
    func send(_ word: Data) {
        WCSession.default.sendMessageData(word, replyHandler: nil) { @Sendable _ in }
    }

    /// Only Apple Health can open the watch app from here. When it can't, the hike appears once the hiker opens it.
    func wake() {
        guard HKHealthStore.isHealthDataAvailable(), WCSession.isSupported(),
            WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled
        else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .hiking
        configuration.locationType = .outdoor
        Task { try? await health.startWatchApp(toHandle: configuration) }
    }
}

/// Lets the iPhone go on by itself when the watch isn't heard of any more.
///
/// In the background iOS only lets an app use GPS that began with that in front. So once the hiker has seen the hike here, this
/// stays awake with a place that is only good to some 3 km, which takes next to nothing from the battery. Without that it can
/// only say that the watch is gone.
@MainActor
final class StandBy {
    private static let notice = "contact"
    /// So long after the last word, s: a little later than `HikePair` gives up.
    private static let noticeAfter = 120.0

    private var service: CLServiceSession?
    private var background: CLBackgroundActivitySession?
    private let manager = CLLocationManager()

    var isOn: Bool { background != nil }

    /// - Parameter isNeeded: The watch records the hike.
    func update(isNeeded: Bool) {
        if !isNeeded { return stop() }
        guard background == nil, Whereabouts.isAllowed, UIApplication.shared.applicationState == .active else { return }
        service = CLServiceSession(authorization: .whenInUse)
        background = CLBackgroundActivitySession()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 3000
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }

    private func stop() {
        guard background != nil else { return }
        manager.stopUpdatingLocation()
        background?.invalidate()
        service?.invalidate()
        (background, service) = (nil, nil)
    }

    /// Each word from the watch puts it off, so it only comes when there are none any more.
    func heard(isNeeded: Bool) {
        let center = UNUserNotificationCenter.current()
        guard isNeeded, !isOn, UIApplication.shared.applicationState != .active else {
            return center.removePendingNotificationRequests(withIdentifiers: [Self.notice])
        }
        let content = UNMutableNotificationContent()
        content.title = "No contact with your Apple Watch"
        content.body = "Open TrailGood, and your iPhone goes on with the hike."
        content.sound = Announcer.sound
        center.add(
            UNNotificationRequest(
                identifier: Self.notice, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: Self.noticeAfter, repeats: false)))
    }
}
