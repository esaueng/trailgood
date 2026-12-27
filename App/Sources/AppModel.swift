import Foundation
import Observation
import TrailKit

@MainActor @Observable
final class AppModel {
    enum State {
        case opening
        case ready(OfflinePack)
        case failed(String)
    }

    private(set) var state = State.opening
    private(set) var recordings: [HikeRecording] = []
    /// The hike being followed.
    var session: HikeSession?
    /// A hike that was never ended, from too long ago to go on without asking.
    var forgotten: HikeRecording?
    /// Why a hike could not start or be deleted, for an alert.
    var problem: String?

    let whereabouts = Whereabouts()
    let store = HikeStore(root: URL.applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory))

    func open() async {
        guard case .opening = state else { return }
        do {
            let pack = try await Self.openPack()
            // Before the list shows, so a tap on another hike cannot get in the way.
            await resumeUnfinished(in: pack)
            state = .ready(pack)
        } catch {
            // Saved hikes do not need the pack.
            reload()
            state = .failed(error.localizedDescription)
        }
    }

    func start(_ hike: Hike) async {
        guard session == nil else { return }
        do {
            let isThere = whereabouts.isTooFar(from: hike) == false
            session = try await HikeSession.start(hike, isThere: isThere, store: store)
        } catch is CancellationError {
            // The hiker has gone back.
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
    }

    func goOn(with recording: HikeRecording) async {
        guard session == nil, case .ready(let pack) = state,
            let hike = pack.hikes.first(where: { $0.id == recording.hikeID })
        else { return }
        do {
            session = try await HikeSession.resume(recording, hike: hike, store: store)
        } catch {
            problem = "Couldn’t go on with your hike. \(error.localizedDescription)"
        }
    }

    /// Ends and saves a hike that does not go on.
    func finish(_ recording: HikeRecording) {
        do {
            try store.close(recording)
        } catch {
            problem = "Couldn’t save your hike on \(recording.hikeName). \(error.localizedDescription)"
        }
        reload()
    }

    /// Ends the hike without keeping it.
    func discard(_ session: HikeSession) {
        do {
            try session.discard()
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        close()
    }

    func close() {
        session = nil
        reload()
    }

    func delete(_ recording: HikeRecording) {
        do {
            try store.delete(recording)
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        reload()
    }

    /// Where the hiker went, for a map. Empty when nothing usable was recorded.
    func lines(of recording: HikeRecording) async -> [[Coordinate]] {
        (try? await Self.readLines(of: recording, in: store)) ?? []
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func readLines(of recording: HikeRecording, in store: HikeStore) async throws -> [[Coordinate]] {
        try store.lines(of: recording)
    }

    private func reload() { recordings = store.all().filter { $0.endedAt != nil } }

    /// Goes on with a hike the app was following when it was closed or the phone ran out of power. After more
    /// than a short while the hiker may be at home, so the app asks first. One that can’t go on, such as when a
    /// newer pack no longer has it, is kept in My hikes.
    private func resumeUnfinished(in pack: OfflinePack) async {
        for unfinished in store.all() where unfinished.endedAt == nil {
            if session == nil, forgotten == nil, let hike = pack.hikes.first(where: { $0.id == unfinished.hikeID }) {
                if (try? await Self.isRecent(unfinished, in: store)) != true {
                    forgotten = unfinished
                    continue
                }
                session = try? await HikeSession.resume(unfinished, hike: hike, store: store)
                if session != nil { continue }
            }
            finish(unfinished)
        }
        reload()
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func isRecent(_ recording: HikeRecording, in store: HikeStore) async throws -> Bool {
        try store.isRecent(recording, at: Date.now.timeIntervalSince1970)
    }

    @concurrent
    private static func openPack() async throws -> OfflinePack {
        guard let zip = Bundle.main.url(forResource: "northeast-michigan", withExtension: "zip") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var root = URL.applicationSupportDirectory.appending(path: "Packs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The pack comes with the app, so a backup would only repeat it.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return try OfflinePack.install(zip: zip, in: root)
    }
}
