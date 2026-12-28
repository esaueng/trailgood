import TrailKit
import UserNotifications
import WatchKit

enum ThisDevice {
    static let side = HikeSide.watch
    /// The one a hike can be on as well.
    static let other = "iPhone"
    static let name = "Apple Watch"
    /// How often to look whether GPS is lost and it has got later. Rarer than on the phone, for the battery.
    static let tick = Duration.seconds(5)
    /// With the wrist down the face is still there.
    static let unseenTick: Duration? = nil

    /// How much is left, 0 to 1. Nil while it charges, or when watchOS doesn't say.
    @MainActor static var battery: Double? {
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        guard device.batteryState == .unplugged, device.batteryLevel >= 0 else { return nil }
        return Double(device.batteryLevel)
    }
}

/// Taps the hiker's wrist. "Off the trail" and "closed part" feel different, so nobody has to look.
@MainActor
enum Announcer {
    /// Built from Apple's own taps, as a watch offers no others. See the table in DESIGN.md.
    enum Taps {
        case closed, offTrail, lost, arrived

        init?(_ warning: Warning) {
            switch warning.event {
            // Something to look at, and nothing to do at once. The face says what.
            case nil: self = .lost
            case .nearClosed, .onClosed: self = .closed
            case .offTrail, .offRoute: self = .offTrail
            case .gpsLost, .driving: self = .lost
            case .backAtStart, .endOfRoute: self = .arrived
            // The screen says so, and nothing has to be done.
            case .reachedTrail, .backOnTrail, .gpsBack: return nil
            }
        }

        /// Each tap, and how long until the next can be told from it. One played too early cuts the last one off.
        var pattern: [(tap: WKHapticType, pause: Duration)] {
            let long = (WKHapticType.notification, Duration.seconds(1.4))
            let short = (WKHapticType.directionUp, Duration.seconds(0.7))
            return switch self {
            case .closed: [long, short, short, short]
            case .offTrail: [short, short]
            case .lost: [long]
            case .arrived: [short]
            }
        }
    }

    private static var playing: (taps: Taps, task: Task<Void, Never>)?

    static func prepare() {}

    /// The watch has its own switch for sounds, and taps in any case.
    nonisolated static var sound: UNNotificationSound { .default }

    /// Whether watchOS has been given an answer. An answer on the iPhone can count for the watch too: Apple says that either
    /// app asks. So the watch only asks while this says that nobody has answered.
    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func mayNotify() async -> Bool { [.authorized, .provisional].contains(await status()) }

    static func ask() async {
        guard await status() == .notDetermined else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func announce(_ warning: Warning) {
        if let taps = Taps(warning) { play(taps) }
        // Only a workout lets an app tap the wrist with the screen off. Without one a notification has to do it.
        if !WristWorkout.shared.isRunning, WKApplication.shared().applicationState != .active,
            let notification = warning.notification
        {
            UNUserNotificationCenter.current().add(notification)
        }
    }

    /// One after the other. Only one about a closed part doesn't wait.
    static func play(_ taps: Taps) {
        let before = playing
        if taps == .closed, before?.taps != .closed { before?.task.cancel() }
        let task = Task {
            await before?.task.value
            for (tap, pause) in taps.pattern {
                if Task.isCancelled { return }
                WKInterfaceDevice.current().play(tap)
                try? await Task.sleep(for: pause)
            }
        }
        playing = (taps, task)
    }
}
