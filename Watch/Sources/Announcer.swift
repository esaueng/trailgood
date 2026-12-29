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

    private static let queue = TapQueue { WKInterfaceDevice.current().play($0) }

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

    /// Only a workout lets an app tap the wrist with the screen off. Without one a notification has to do it.
    private static var mayTap: Bool {
        WristWorkout.shared.isRunning || WKApplication.shared().applicationState == .active
    }

    /// - Parameter given: Called once the hiker has got it: when the last of its taps was played, or watchOS shows it.
    static func announce(_ warning: Warning, given: @escaping @MainActor () -> Void = {}) {
        let isAwake = mayTap
        if let taps = Taps(warning) { queue.add(taps) { if isAwake, mayTap { given() } } }
        if !isAwake, let notification = warning.notification {
            Task { if await UNUserNotificationCenter.current().give(notification) { given() } }
        }
    }

    static func play(_ taps: Taps) { queue.add(taps) {} }
}

/// Plays taps one after the other. Only one about a closed part doesn't wait. What that cuts off comes again after it, from the
/// beginning, so that no warning is ever lost to another one.
@MainActor
final class TapQueue {
    private struct Item {
        let taps: Announcer.Taps
        let given: @MainActor () -> Void
    }
    private var waiting: [Item] = []
    private var playing: (taps: Announcer.Taps, task: Task<Bool, Never>)?
    private var isOn = false
    private let tap: (WKHapticType) -> Void
    private let wait: (Duration) async throws -> Void

    init(
        wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        tap: @escaping (WKHapticType) -> Void
    ) { (self.wait, self.tap) = (wait, tap) }

    /// - Parameter given: Called once all of it was played, and can't be cut off any more.
    func add(_ taps: Announcer.Taps, given: @escaping @MainActor () -> Void) {
        let item = Item(taps: taps, given: given)
        if taps == .closed {
            putAfterClosed(item)
            if let playing, playing.taps != .closed { playing.task.cancel() }
        } else {
            waiting.append(item)
        }
        if !isOn {
            isOn = true
            Task { await playAll() }
        }
    }

    private func putAfterClosed(_ item: Item) {
        waiting.insert(item, at: waiting.prefix { $0.taps == .closed }.count)
    }

    private func playAll() async {
        while !waiting.isEmpty {
            let item = waiting.removeFirst()
            let task = Task { await play(item) }
            playing = (item.taps, task)
            if await !task.value { putAfterClosed(item) }
            playing = nil
        }
        isOn = false
    }

    /// False when it was cut off.
    private func play(_ item: Item) async -> Bool {
        let pattern = item.taps.pattern
        for (i, (type, pause)) in pattern.enumerated() {
            if Task.isCancelled { return false }
            tap(type)
            // Nothing cuts this one off, and the iPhone waits to hear of it.
            if item.taps == .closed, i == pattern.count - 1 { item.given() }
            try? await wait(pause)
        }
        if Task.isCancelled { return false }
        if item.taps != .closed { item.given() }
        return true
    }
}
