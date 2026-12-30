import Foundation
import Observation
import SwiftUI
import TrailKit

/// Whether finished hikes go into Apple Health, and how far that is.
@MainActor @Observable
final class HealthHikes {
    private static let key = "healthSince"

    private(set) var access: AppleHealth.Access
    /// Hikes that ended at this time or later are saved, Unix seconds. Nil when the hiker doesn't want that.
    private var since: Double? {
        didSet { UserDefaults.standard.set(since, forKey: Self.key) }
    }
    /// How many of the finished hikes are added. Nil when the hiker hasn't asked for that, or it is done.
    private(set) var progress: HealthSaver.Progress?
    /// What came of it.
    private(set) var result: HealthSaver.Result?
    /// Apple's screen didn't come up, or was left without an answer.
    private(set) var gotNoAnswer = false
    /// A hike has its workout now.
    @ObservationIgnored var onSaved: () -> Void = {}

    private let library = AppleHealth()
    private let saver: HealthSaver

    init(store: HikeStore) {
        saver = HealthSaver(store: store, library: library)
        access = library.access
        since = UserDefaults.standard.object(forKey: Self.key) as? Double
    }

    /// Never while nothing can be saved.
    var isOn: Bool { since != nil && access == .allowed }

    /// The permission can change in Settings, and what failed before may work now.
    func look() {
        access = library.access
        saveWaiting()
    }

    func turn(on: Bool) async {
        (result, gotNoAnswer) = (nil, false)
        guard on else {
            since = nil
            return await saver.stop()
        }
        do { try await library.ask() } catch { gotNoAnswer = true }
        access = library.access
        guard access == .allowed else { return }
        gotNoAnswer = false
        // Taken away and given back, it goes on from where it was.
        if since == nil { since = Date.now.timeIntervalSince1970 }
        saveWaiting()
    }

    /// With the switch off, this only removes what is left there of deleted hikes.
    func saveWaiting() {
        guard access == .allowed else { return }
        let since = since
        Task { note(await saver.saveWaiting(since: since)) }
    }

    /// Also the hikes from before it was turned on. Those that fail are tried again like any other.
    func addFinished() async {
        guard isOn, progress == nil else { return }
        since = 0
        (progress, result) = (.init(), nil)
        let result = await saver.saveWaiting(since: 0) { [weak self] in await self?.show($0) }
        (progress, self.result) = (nil, result)
        note(result)
    }

    private func show(_ progress: HealthSaver.Progress) { self.progress = progress }

    private func note(_ result: HealthSaver.Result) {
        if result.saved > 0 { onSaved() }
        access = library.access
    }

    /// False when it wasn't there.
    func remove(_ workout: UUID) async throws -> Bool { try await saver.remove(workout) }

    func deleteAll(alsoFromHealth: Bool, except kept: Set<HikeRecording.ID>) async -> DeletedHikes {
        await saver.deleteAll(alsoFromHealth: alsoFromHealth, except: kept)
    }
}

/// Tries again when the app is opened, and right after a hike.
struct SavesToHealth: ViewModifier {
    let model: AppModel
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: phase, initial: true) {
                guard phase == .active else { return }
                model.health.look()
                Task { await model.hearts.look() }
            }
            .onChange(of: model.session?.isSaved) { model.health.saveWaiting() }
    }
}
