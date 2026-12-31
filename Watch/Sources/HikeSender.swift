import Foundation
import Observation
import TrailKit
import WatchConnectivity

/// All that goes between the watch and the iPhone.
///
/// Sends finished hikes there, whenever it is near again, and deletes each one here once the iPhone has said that it is
/// saved there. `HikeOutbox` decides when. The other way come newer trails and closures, and the hiker's own routes and
/// favorites, and the maps from close up: this keeps them, and says which the watch has. What is said about a hike under way goes on to `HikeCompanion`.
@MainActor @Observable
final class HikeSender: NSObject {
    /// The name of the task that looks again in the background while hikes wait.
    nonisolated static let refresh = "hikes"
    private static let sentKey = "sent"
    private static let paceKey = "pace"
    private static let takenKey = "taken"
    private static let beforeKey = "before"

    /// How many hikes are still only on the watch.
    private(set) var waiting = 0

    private let store: HikeStore
    private let link: any PhoneLink
    private let defaults: UserDefaults
    private let folder = URL.applicationSupportDirectory.appending(path: "Outbox", directoryHint: .isDirectory)
    /// What came of sending each hike.
    private var sent: [UUID: HikeOutbox.Sent] {
        get {
            defaults.data(forKey: Self.sentKey).flatMap {
                try? JSONDecoder().decode([UUID: HikeOutbox.Sent].self, from: $0)
            } ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.sentKey) }
    }
    /// Hikes whose workout may still come. Each waits for that, but not forever, so that the iPhone learns of both
    /// together. The others don't wait.
    private var held: Set<UUID> = []
    /// Where newer trails go. It checks them.
    nonisolated private let trails: Library
    /// Where the hiker's routes and favorites go.
    nonisolated private let own: OwnListStore
    /// Where the maps from close up go. It checks them.
    nonisolated private let maps: MapShelf
    /// What the watch has, until the system has taken the word.
    private var word: WatchWord?
    /// The watch asks for nothing during a hike, so what still waited to be said isn't said any more. After the hike it says
    /// what it has then.
    var isHiking = false { didSet { if isHiking { word = nil } } }
    /// Newer trails, routes or maps have come from the iPhone, and are kept. Or it has said that it wants no maps here, or wants them again.
    var onTrails: (() -> Void)?

    /// Something about the hike under way.
    @ObservationIgnored var onWord: ((Data) async -> Void)?
    /// The iPhone can be reached now, or can't any more.
    @ObservationIgnored var onReach: (() -> Void)?

    private let units: Setting<UnitChoice>
    private let warnings: Setting<WarningChoices>
    private let screen: Setting<HikeScreenPick>
    /// Whether the hiker wants the maps from close up on the watch, as they have said it on the iPhone.
    let wantsMaps: Setting<Bool>

    init(
        store: HikeStore, trails: Library, own: OwnListStore, maps: MapShelf = .ofTheApp,
        link: any PhoneLink = SystemLink(),
        defaults: UserDefaults = .standard,
        units: Setting<UnitChoice> = Units.choice, warnings: Setting<WarningChoices> = WarningChoices.choice,
        screen: Setting<HikeScreenPick> = HikeScreen.choice, wantsMaps: Setting<Bool> = MapShelf.isWanted
    ) {
        (self.store, self.trails, self.link, self.defaults, self.units) = (store, trails, link, defaults, units)
        (self.own, self.maps) = (own, maps)
        (self.warnings, self.screen, self.wantsMaps) = (warnings, screen, wantsMaps)
        super.init()
        putBack()
    }

    func activate() {
        link.open(for: self)
        #if DEBUG
            handOver()
        #endif
    }

    #if DEBUG
        /// The same as the system does, off the main thread too.
        private func handOver() {
            // Once the test has written it there.
            if let file = ProcessInfo.processInfo.environment["SCREEN_FROM"].map({ URL(filePath: $0) }) {
                Task {
                    while true {
                        if let name = try? String(contentsOf: file, encoding: .utf8),
                            let look = HikeScreen(rawValue: name),
                            let written = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                                .contentModificationDate
                        {
                            return take(HikeLink.Word(screen: HikeScreenPick(look, at: written.timeIntervalSince1970)))
                        }
                        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    }
                }
            }
            Task { @concurrent in if await own.keepNextOfATest() { await MainActor.run { onTrails?() } } }
            Task { @concurrent in
                guard let (file, metadata) = Library.sentByATest else { return }
                let isKept = keep(file, metadata)
                try? FileManager.default.removeItem(at: file)
                if isKept { await MainActor.run { onTrails?() } }
            }
        }
    #endif

    /// How fast the hiker usually is, as the iPhone last said, or else the rule.
    var pace: PersonalPace {
        defaults.data(forKey: Self.paceKey).flatMap { HikeLink.pace(in: [HikeLink.pace: $0]) } ?? .rule
    }

    func take(pace: PersonalPace) { defaults.set(HikeLink.context(pace)[HikeLink.pace], forKey: Self.paceKey) }

    /// What the iPhone last said. An older app there says less, and that stays as it is.
    func take(_ word: HikeLink.Word) {
        if let pace = word.pace { take(pace: pace) }
        if let units = word.units, units != self.units.value { self.units.value = units }
        if let warnings = word.warnings, warnings != self.warnings.value { self.warnings.value = warnings }
        // It can be older than what was picked here since.
        if let screen = word.screen { self.screen.take(screen) }
        if let maps = word.maps, maps != wantsMaps.value {
            wantsMaps.value = maps
            onTrails?()
        }
    }

    // MARK: What has stopped the app

    nonisolated private var notes: StepNotes? { trails.notes }

    /// The same words each time are the same thing: the system keeps the last ones, and the app reads them whenever it opens.
    nonisolated private static func thing(_ words: [String: Any]) -> StepNotes.Thing {
        var hash = ShortHash()
        for (key, value) in words.sorted(by: { $0.key < $1.key }) {
            hash.add(key.utf8)
            if let data = value as? Data { hash.add(data) } else if let text = value as? String { hash.add(text.utf8) }
        }
        return .init(.word, hash.text)
    }

    /// Reads what the iPhone has said, and notes that. Nil when it has stopped the app before.
    nonisolated func hear(_ context: [String: Any]) -> (
        word: HikeLink.Word, name: String, step: StepNotes.Step?
    )? {
        let thing = Self.thing(context)
        guard notes?.isAside(thing) != true else { return nil }
        let step = notes?.begin(.hear, [thing])
        return (HikeLink.Word(context), thing.name, step)
    }

    /// What was before is kept, as what is taken now is read again at the next launch.
    func take(_ heard: (word: HikeLink.Word, name: String, step: StepNotes.Step?)) {
        if notes != nil, heard.name != defaults.string(forKey: Self.takenKey) {
            let pace = defaults.data(forKey: Self.paceKey).map { _ in pace }
            let before = HikeLink.Word(
                pace: pace, units: units.value, warnings: warnings.value, maps: wantsMaps.value)
            defaults.set(before.context, forKey: Self.beforeKey)
            defaults.set(heard.name, forKey: Self.takenKey)
        }
        take(heard.word)
        heard.step?.end()
    }

    /// The words that were taken last have stopped the app.
    private func putBack() {
        guard let notes, let name = defaults.string(forKey: Self.takenKey), notes.isAside(.init(.word, name)) else {
            return
        }
        defaults.removeObject(forKey: Self.takenKey)
        defaults.removeObject(forKey: Self.paceKey)
        take(HikeLink.Word(defaults.dictionary(forKey: Self.beforeKey) ?? [:]))
    }

    func hold(_ hike: UUID) { held.insert(hike) }

    /// It has its workout, or gets none.
    func release(_ hike: UUID) {
        held.remove(hike)
        send()
    }

    private func finished() -> [HikeRecording] { store.all().filter { $0.endedAt != nil } }

    /// Until when a hike waits for its workout. Nil when it doesn't.
    private func heldUntil(_ recording: HikeRecording) -> Double? {
        held.contains(recording.id)
            ? HikeOutbox.waitsForWorkout(recording, now: Date.now.timeIntervalSince1970) : nil
    }

    /// Sends what is due, and sees to it that the app looks again when the next is. While nothing waits, nothing wakes it.
    func send() {
        let kept = finished()
        waiting = kept.count
        guard link.isActive else { return }
        if let word, link.say(word) { self.word = nil }
        let now = Date.now.timeIntervalSince1970
        let plan = plan(for: kept, isNear: link.isNear, now: now)
        for hike in plan.cancel { link.takeBack(hike) }
        for recording in kept where plan.send.contains(recording.id) {
            let file = folder.appending(path: "\(recording.id.uuidString)-\(UUID().uuidString)")
            sent[recording.id] = HikeOutbox.Sent(file.lastPathComponent, at: now, after: sent[recording.id])
            do {
                // Each time a new file, as an earlier one may still be on its way.
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try store.parcel(of: recording).write(to: file)
                link.send(file, of: recording.id)
            } catch {
                // Such as on a full watch.
                hasFailed(recording.id, file.lastPathComponent)
            }
        }
        // What has just failed counts too.
        let left = self.plan(for: kept, now: now)
        if let next = left.send.isEmpty ? left.next : now + 60 { link.wake(at: Date(timeIntervalSince1970: next)) }
    }

    private func plan(for kept: [HikeRecording], isNear: Bool = false, now: Double) -> HikeOutbox.Plan {
        HikeOutbox.plan(
            kept: Set(kept.map(\.id)),
            held: Dictionary(uniqueKeysWithValues: kept.compactMap { hike in heldUntil(hike).map { (hike.id, $0) } }),
            onTheWay: link.onTheWay, sent: sent, isNear: isNear, now: now)
    }

    /// - Parameters:
    ///   - workout: The one that the hike came to the iPhone with.
    ///   - end: When it was over there.
    func isSaved(_ id: UUID, with workout: UUID?, endedAt end: Double? = nil) {
        guard let recording = store.saved(id) else { return sent[id] = nil }
        // Its workout may still come, or has come since, or the hike has gone on: then it goes there once more.
        guard heldUntil(recording) == nil, HikeOutbox.isDone(recording, saved: workout, endedAt: end) else {
            sent[id] = nil
            return send()
        }
        try? store.delete(recording, isElsewhere: true)
        sent[id] = nil
        waiting = finished().count
    }

    private func hasFailed(_ id: UUID, _ file: String) {
        sent[id]?.fail(file, at: Date.now.timeIntervalSince1970)
    }

    /// The system is done with a file. Also when that has arrived somebody has to look again: the answer can get lost, or the
    /// iPhone be full.
    func isDone(with file: String, of id: UUID, hasFailed: Bool) {
        if hasFailed { self.hasFailed(id, file) }
        send()
    }

    /// The iPhone has the hike already, and its workout only came now.
    func tell(_ workout: UUID, of hike: UUID) {
        link.tell([HikeLink.hike: hike.uuidString, HikeLink.workout: workout.uuidString])
    }

    /// A map is on the watch now, so the iPhone can send the next one. This opens the app there, which `say` doesn't.
    func hasTakenMap() { if link.isActive { link.tell([HikeLink.maps: "taken"]) } }

    /// What the watch has, for the iPhone to know what to send. Waits until the system is ready.
    func say(_ word: WatchWord) {
        // The library can have given it just before the hike began.
        guard !isHiking else { return }
        self.word = link.isActive && link.say(word) ? nil : word
    }

    /// What the iPhone sends can wake the app. It stays awake until that is dealt with.
    func takeAnswers() async {
        activate()
        for _ in 0..<20 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

extension HikeSender: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?
    ) {
        // It can have come while the app was closed.
        let heard = hear(session.receivedApplicationContext)
        Task { @MainActor in
            if let heard { take(heard) }
            send()
            onReach?()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData word: Data) {
        Task { @MainActor in await onWord?(word) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let heard = hear(context)
        Task { @MainActor in if let heard { take(heard) } }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isNear = session.isReachable
        Task { @MainActor in
            if isNear { send() }
            onReach?()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        // The hike stays here then, and goes to the iPhone once more.
        let thing = Self.thing(info)
        guard notes?.isAside(thing) != true, let id = HikeLink.id(HikeLink.saved, in: info) else { return }
        let step = notes?.begin(.hear, [thing])
        let workout = HikeLink.id(HikeLink.workout, in: info)
        let end = HikeLink.time(HikeLink.ended, in: info)
        Task { @MainActor in
            isSaved(id, with: workout, endedAt: end)
            step?.end()
        }
    }

    /// The file is gone when this returns, so it is kept right here.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard keep(file.fileURL, file.metadata) else { return }
        Task { @MainActor in onTrails?() }
    }

    /// False for what this app doesn't know or has left aside, and where there is no room for it.
    nonisolated func keep(_ file: URL, _ metadata: [String: Any]?) -> Bool {
        // An older iPhone app doesn't say which.
        if let edition = metadata?[HikeLink.edition] {
            return (try? trails.keep(parcel: file, of: (edition as? String).flatMap(Int.init))) != nil
        }
        if let list = metadata?[HikeLink.own] {
            return (try? own.keep(parcel: file, state: list as? String)) != nil
        }
        if let map = metadata?[HikeLink.map] { return (try? maps.keep(file, as: map as? String)) != nil }
        return false
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: (any Error)?) {
        let file = transfer.file.fileURL
        try? FileManager.default.removeItem(at: file)
        guard let id = HikeLink.id(HikeLink.hike, in: transfer.file.metadata) else { return }
        let hasFailed = error != nil
        Task { @MainActor in isDone(with: file.lastPathComponent, of: id, hasFailed: hasFailed) }
    }
}
