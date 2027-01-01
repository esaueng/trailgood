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
        case closed, offTrail, lost, arrived, turn

        init?(_ warning: Warning) {
            if warning.isClosure { self = .closed; return }
            if warning.isTurn { self = .turn; return }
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
            // The ones for left and right only play while an app navigates with a system session, and this one records a workout.
            case .turn: [(.success, .seconds(0.9))]
            }
        }
    }

    private static let queue: TapQueue = {
        let queue = TapQueue(mayTap: { mayTap }) { WKInterfaceDevice.current().play($0) }
        func on(_ name: Notification.Name, _ act: @escaping @MainActor () -> Void) {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated(act)
            }
        }
        on(WKApplication.didBecomeActiveNotification) { isGoingDown = false }
        // Right then, as watchOS can stop the app soon after.
        on(WKApplication.willResignActiveNotification) {
            isGoingDown = true
            queue.look()
        }
        on(WKApplication.didEnterBackgroundNotification) { queue.look() }
        return queue
    }()
    /// The wrist goes down, and watchOS is about to say so.
    private static var isGoingDown = false

    static func prepare() {}

    /// The watch has its own switch for sounds, and taps in any case.
    nonisolated static var sound: UNNotificationSound { .default }
    nonisolated static var turnSound: UNNotificationSound { .default }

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
        WristWorkout.shared.isRunning || (WKApplication.shared().applicationState == .active && !isGoingDown)
    }

    /// - Parameter given: Called once the hiker has got it: when the last of its taps was played, or watchOS shows it.
    static func announce(_ warning: Warning, given: @escaping @MainActor () -> Void = {}) {
        guard let taps = Taps(warning) else { return }
        queue.add(taps, given: given) {
            guard let notification = warning.notification else { return }
            let shown = UNUserNotificationCenter.current().give(notification)
            Task { if await shown.value { given() } }
        }
    }

}

/// Plays taps one after the other. Only one about a closed part doesn't wait. What that cuts off comes again after it, from the
/// beginning, so that no warning is ever lost to another one. Whether the wrist can be tapped is only known when it is one's turn, and
/// can change while it is played. When it can't be, the warning goes its other way.
///
/// A turn is no warning. It is only played when nothing else is, a warning cuts it off, and it doesn't come again after that.
@MainActor
final class TapQueue {
    private struct Item {
        let taps: Announcer.Taps
        let given: @MainActor () -> Void
        let otherwise: @MainActor () -> Void
    }
    private var waiting: [Item] = []
    /// Nil too once `look` has sent it its other way.
    private var playing: (item: Item, task: Task<Bool, Never>, isGiven: Bool)?
    private var isOn = false
    private let mayTap: () -> Bool
    private let tap: (WKHapticType) -> Void
    private let wait: (Duration) async throws -> Void

    init(
        mayTap: @escaping () -> Bool = { true },
        wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        tap: @escaping (WKHapticType) -> Void
    ) { (self.mayTap, self.wait, self.tap) = (mayTap, wait, tap) }

    /// - Parameters:
    ///   - given: Called once all of it was played, and can't be cut off any more.
    ///   - otherwise: Called instead when the wrist can't be tapped, or not to the end.
    func add(
        _ taps: Announcer.Taps, given: @escaping @MainActor () -> Void,
        otherwise: @escaping @MainActor () -> Void = {}
    ) {
        let item = Item(taps: taps, given: given, otherwise: otherwise)
        if taps == .turn {
            if isOn || !waiting.isEmpty || playing != nil { return }
        } else {
            waiting.removeAll { $0.taps == .turn }
            if let playing, playing.item.taps == .turn { playing.task.cancel() }
        }
        if taps == .closed {
            putAfterClosed(item)
            if mayTap(), let playing, playing.item.taps != .closed { playing.task.cancel() }
        } else {
            waiting.append(item)
        }
        look()
        if !isOn, !waiting.isEmpty {
            isOn = true
            Task { await playAll() }
        }
    }

    /// Whether the wrist can be tapped may have changed. When it can't be any more, all that is left goes its other way before this
    /// returns: watchOS can stop the app right after.
    func look() {
        guard !mayTap() else { return }
        var left = waiting
        waiting = []
        if let playing, !playing.isGiven {
            playing.task.cancel()
            left.insert(playing.item, at: 0)
            self.playing = nil
        }
        for item in left { item.otherwise() }
    }

    private func putAfterClosed(_ item: Item) {
        waiting.insert(item, at: waiting.prefix { $0.taps == .closed }.count)
    }

    private func playAll() async {
        while true {
            look()
            if waiting.isEmpty { break }
            let item = waiting.removeFirst()
            let task = Task { await play(item) }
            playing = (item, task, false)
            if await !task.value, playing != nil, item.taps != .turn { putAfterClosed(item) }
            playing = nil
        }
        isOn = false
    }

    /// False when it was cut off.
    private func play(_ item: Item) async -> Bool {
        let pattern = item.taps.pattern
        for (i, (type, pause)) in pattern.enumerated() {
            if Task.isCancelled || !mayTap() { return false }
            tap(type)
            // Nothing cuts this one off, and the iPhone waits to hear of it.
            if item.taps == .closed, i == pattern.count - 1 { give(item) }
            try? await wait(pause)
        }
        if item.taps == .closed { return true }
        if Task.isCancelled || !mayTap() { return false }
        give(item)
        return true
    }

    /// The hiker has got it by its taps. From then on it doesn't go its other way too, also not before `playAll` takes the next.
    private func give(_ item: Item) {
        playing?.isGiven = true
        item.given()
    }
}
