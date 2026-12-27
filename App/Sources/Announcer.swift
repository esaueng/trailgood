import UIKit
import UserNotifications

enum ThisDevice {
    static let name = "iPhone"
    /// How often to look whether GPS is lost and it has got later.
    static let tick = Duration.seconds(1)
}

/// Tells the hiker what to know now: a vibration with the app open, a notification with the phone in a pocket.
@MainActor
enum Announcer {
    /// When a hike begins.
    static func prepare() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    static func announce(_ warning: Warning) {
        guard UIApplication.shared.applicationState != .active else {
            return UINotificationFeedbackGenerator().notificationOccurred(warning.isGoodNews ? .success : .warning)
        }
        if let notification = warning.notification { UNUserNotificationCenter.current().add(notification) }
    }
}
