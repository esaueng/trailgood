import TrailKit
import UserNotifications

/// Something to tell a hiker who isn't looking. How, is up to the `Announcer` of each device.
struct Warning {
    /// What the tracker has noticed. Nil when it is about what comes later.
    let event: HikeTracker.Event?
    /// What comes later.
    let caution: Caution?
    /// Only to see how one is.
    let isTry: Bool
    /// About all of the trail, wherever the hiker is on it.
    private var isShut = false
    /// The next turn, which is no warning. Whatever is one goes before it.
    private(set) var isTurn = false
    private let title: String
    private let text: String

    /// - Parameter guidance: Without a way the hiker faces: nobody knows that when they read it.
    init(_ event: HikeTracker.Event, _ guidance: Guidance, _ estimate: Estimate?, on hike: Hike) {
        (self.event, caution, isTry) = (event, nil, false)
        let band = BandText(guidance, estimate)
        let isAhead = if case .closedAhead = guidance.now { true } else { false }
        // The band can say something else first. This is about what is new.
        (title, text) =
            event == .nearClosed && !isAhead
            ? ("Closed part nearby", BandText.nearby(guidance) ?? hike.name) : (band.title, band.line ?? hike.name)
    }

    /// The whole trail turned out to be closed during the hike, or a part of it that nobody can place. So there is nothing to come near
    /// to that would tell of it.
    init(shut hike: Hike, _ guidance: Guidance, _ estimate: Estimate?) {
        (event, caution, isTry, isShut) = (nil, nil, false, true)
        let band = guidance.now == .allClosed ? BandText(guidance, estimate).line : nil
        (title, text) =
            hike.hasUnplacedClosure
            ? ("Partly closed", Self.unplaced) : ("This trail is closed", band ?? "Follow posted signs.")
    }
    static let unplaced = "A part of this trail is closed. We can’t show where on the map. Follow the signs there."

    init(_ caution: Caution) {
        (event, self.caution, isTry) = (nil, caution, false)
        (title, text) = (caution.title, caution.line)
    }

    /// - Parameter guidance: With a turn, and without a way the hiker faces.
    init(turn guidance: Guidance) {
        (event, caution, isTry, isTurn) = (nil, nil, false, true)
        let words = guidance.turn.map(TurnWords.init)
        (title, text) = (words?.title ?? "Look at the map", words?.line ?? "")
    }

    private init(tried band: BandText) {
        (event, caution, isTry) = (.offTrail, nil, true)
        (title, text) = (band.title, band.line ?? "")
    }

    /// For Settings: like the one for being off the trail, and it says that it is only a try.
    static var tried: Warning { Warning(tried: .tried) }

    var isGoodNews: Bool {
        event.map([.reachedTrail, .backOnTrail, .gpsBack, .backAtStart, .endOfRoute].contains) ?? false
    }
    var isClosure: Bool { isShut || event == .nearClosed || event == .onClosed }

    /// Nil for what isn't worth a notification.
    var notification: UNNotificationRequest? {
        if [.reachedTrail, .backOnTrail, .gpsBack].contains(event) { return nil }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = (title, text)
        content.sound = isTurn ? Announcer.turnSound : Announcer.sound
        return UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }

    private static let turn = "turn"

    /// A turn that was taken isn't among the notifications any more.
    @MainActor static func forgetTurn() {
        // Tests of what the app works out run without one.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [turn])
    }

    /// A new warning replaces the last of its kind. One about a closed part and one about what comes later are only replaced by
    /// another such.
    private var identifier: String {
        isTry ? "try" : isTurn ? Self.turn : isClosure ? "closure" : caution.map { $0.kind.rawValue } ?? "hike"
    }
}

extension UNUserNotificationCenter {
    /// The system has it when this returns, as the app can be stopped at any moment after that.
    /// - Returns: Whether it is shown, which is only known later.
    @MainActor func give(_ notification: UNNotificationRequest) -> Task<Bool, Never> {
        let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
        add(notification) { @Sendable in
            answer.yield($0 == nil)
            answer.finish()
        }
        return Task {
            for await isTaken in answers where isTaken {
                return [.authorized, .provisional].contains(await notificationSettings().authorizationStatus)
            }
            return false
        }
    }
}
