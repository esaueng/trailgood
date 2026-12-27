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
    /// Why a hike could not start or be deleted, for an alert.
    var problem: String?

    let store = HikeStore(root: URL.applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory))

    func open() async {
        guard case .opening = state else { return }
        do {
            let pack = try await Self.openPack()
            // Before the list shows, so a tap on another hike cannot get in the way.
            await resumeUnfinished(in: pack)
            state = .ready(pack)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func start(_ hike: Hike) async {
        guard session == nil else { return }
        do {
            session = try await HikeSession.start(hike, store: store)
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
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

    private func reload() { recordings = store.all().filter { $0.endedAt != nil } }

    /// Goes on with a hike the app was following when it was closed or the phone ran out of power. One
    /// that can’t go on, such as when a newer pack no longer has it, is kept in My hikes.
    private func resumeUnfinished(in pack: OfflinePack) async {
        for unfinished in store.all() where unfinished.endedAt == nil {
            if session == nil, let hike = pack.hikes.first(where: { $0.id == unfinished.hikeID }) {
                session = try? await HikeSession.resume(unfinished, hike: hike, store: store)
                if session != nil { continue }
            }
            do {
                try store.close(unfinished)
            } catch {
                problem = "Couldn’t open your hike on \(unfinished.hikeName). \(error.localizedDescription)"
            }
        }
        reload()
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
