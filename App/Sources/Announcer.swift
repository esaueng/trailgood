import AudioToolbox
import TrailKit
import UIKit
import UserNotifications

enum ThisDevice {
    static let side = HikeSide.phone
    /// The one a hike can be on as well.
    static let other = "Apple Watch"
    static let name = "iPhone"
    /// How often to look whether GPS is lost and it has got later.
    static let tick = Duration.seconds(1)
    /// The same with the screen off, for the battery.
    static let unseenTick: Duration? = .seconds(5)

    /// How much is left, 0 to 1. Nil while it charges, or when iOS doesn't say, as in the simulator.
    @MainActor static var battery: Double? {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        guard device.batteryState == .unplugged, device.batteryLevel >= 0 else { return nil }
        return Double(device.batteryLevel)
    }
}

/// Tells the hiker what to know now: a vibration with the app open, a notification with the phone in a pocket.
@MainActor
enum Announcer {
    /// When a hike begins.
    static func prepare() {
        #if DEBUG
            // Tests of what the app works out run without it, and iOS stops whatever asks for notifications there.
            guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        #endif
        Task { await ask() }
    }

    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// - Parameter given: Called once the hiker has got it.
    static func announce(_ warning: Warning, given: @escaping @MainActor () -> Void = {}) {
        guard UIApplication.shared.applicationState != .active else {
            buzz(warning)
            return given()
        }
        guard let notification = warning.notification else { return }
        let shown = UNUserNotificationCenter.current().give(notification)
        Task {
            let isShown = await shown.value
            // The hiker can have opened the app in that moment, and then iOS shows none.
            let isOpen = UIApplication.shared.applicationState == .active
            if isOpen { buzz(warning) }
            if isShown || isOpen { given() }
        }
    }

    private static func buzz(_ warning: Warning) {
        // Nothing like a warning, and without its sound.
        if warning.isTurn { return UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
        UINotificationFeedbackGenerator().notificationOccurred(warning.isGoodNews ? .success : .warning)
        if !warning.isGoodNews, WarningChoices.choice.value.sound { AudioServicesPlaySystemSound(chime) }
    }

    // MARK: Sound

    /// Made by `scripts/make-sounds.py`.
    private nonisolated static let chimeFile = "warning.caf"
    /// Nothing to hear. A notification without any sound doesn't vibrate either.
    private nonisolated static let silentFile = "silent.caf"

    /// Of a notification. iOS plays none while the iPhone is set to silent.
    nonisolated static var sound: UNNotificationSound {
        UNNotificationSound(named: .init(WarningChoices.choice.value.sound ? chimeFile : silentFile))
    }

    /// Of a turn: never the one of a warning.
    nonisolated static var turnSound: UNNotificationSound {
        WarningChoices.choice.value.sound ? .default : UNNotificationSound(named: .init(silentFile))
    }

    /// The same with the app open.
    private static let chime: SystemSoundID = {
        var id: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: chimeFile, withExtension: nil) {
            AudioServicesCreateSystemSoundID(url as CFURL, &id)
        }
        return id
    }()

    // MARK: Trying it

    /// "Try a warning". It vibrates and sounds like a real one with the app open, and gives the words to show. Whoever locks the
    /// iPhone within a few seconds gets it there too. Nothing of it stays.
    ///
    /// - Returns: The band to show, and whether iOS lets the app give warnings while the iPhone is locked. When not, say that.
    static func tryOne() async -> (band: BandText, mayNotify: Bool) {
        let center = UNUserNotificationCenter.current()
        buzz(.tried)
        let mayNotify = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if mayNotify, let request = Warning.tried.notification {
            // With the app open iOS shows none.
            let later = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
            try? await center.add(
                UNNotificationRequest(identifier: request.identifier, content: request.content, trigger: later))
        }
        return (.tried, mayNotify)
    }
}
