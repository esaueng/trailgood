import Foundation
import Synchronization

/// Where hikes are sent: the service of TrailGood, or a stand-in for tests.
public protocol HikeBox: Sendable {
    /// - Parameter name: The SHA-256 of the key, which stays here.
    func put(_ body: Data, as name: String) async throws(HikeBoxProblem)
    /// For good, also when it isn't there yet: one that is still on its way may not be stored after this.
    func remove(_ name: String, key: Data) async throws(HikeBoxProblem)
}

public enum HikeBoxProblem: Error, Sendable {
    /// The request never left the iPhone.
    case noConnection
    /// The connection broke, so nobody knows whether it has arrived.
    case broken
    /// The service is there, but can't take anything now.
    case notNow
    /// The service has looked at this hike and doesn't take it, or it was taken back.
    case refused
}

/// Sends what waits, and takes back what the hiker wants back. It tries only when it is asked to: after a tap, when the app is
/// opened, and about once a minute while it is open and something still waits.
public actor HikeSender {
    private let hikes: HikeStore
    private let sent: SentHikes
    private let box: any HikeBox
    private let last = Mutex<Task<HikeBoxProblem?, Never>?>(nil)

    public init(hikes: HikeStore, sent: SentHikes, box: any HikeBox) {
        (self.hikes, self.sent, self.box) = (hikes, sent, box)
        tidy()
    }

    /// The app can have been closed right after a hike was deleted. Needs no connection.
    private nonisolated func tidy() {
        let isThere = FileManager.default.fileExists(atPath: hikes.root.path)
        sent.forget { isThere && !hikes.hasFolder($0) }
    }

    /// One round after the other, so that a hike which is on its way has arrived before it is taken back.
    ///
    /// - Parameter mayConnect: Asked before each request. False during a hike.
    /// - Returns: Why something still waits. Nil when nothing does, or when it may not connect.
    @discardableResult
    public func run(mayConnect: @escaping @Sendable () async -> Bool) async -> HikeBoxProblem? {
        let round = last.withLock { last in
            let before = last
            let round = Task {
                await withTaskCancellationHandler {
                    _ = await before?.value
                } onCancel: {
                    before?.cancel()
                }
                return await self.round(mayConnect)
            }
            last = round
            return round
        }
        return await round.value
    }

    /// Stops at once, also in the middle of a request: a hike begins. What was on its way waits, as nobody knows whether it has
    /// arrived, and goes with the next round.
    public nonisolated func stop() {
        let round = last.withLock(\.self)
        round?.cancel()
    }

    private func round(_ mayConnect: @Sendable () async -> Bool) async -> HikeBoxProblem? {
        tidy()
        guard let entries = try? sent.entries else { return .notNow }
        var problem: HikeBoxProblem?
        for entry in entries where [.waiting, .leaving, .takingBack].contains(entry.state) {
            guard await mayConnect(), !Task.isCancelled else { return nil }
            do {
                // As it is now, not as it was when the round began.
                if let (line, wasMaybeThere) = try sent.leaves(entry.key) {
                    switch await put(line.body, as: entry.name) {
                    case nil: try sent.hasLeft(entry.key, now: .sent)
                    // An earlier try may have arrived all the same.
                    case .refused: try sent.hasLeft(entry.key, now: wasMaybeThere ? .takingBack : .refused)
                    case .noConnection where !wasMaybeThere:
                        try sent.hasLeft(entry.key, now: .waiting)
                        return .noConnection
                    case let problem?: return Task.isCancelled ? nil : problem
                    }
                }
                guard try sent.entries.contains(where: { $0.key == entry.key && $0.state == .takingBack }) else {
                    continue
                }
                guard await mayConnect(), !Task.isCancelled else { return nil }
                try await box.remove(entry.name, key: entry.key)
                try sent.isGone(entry.key)
            } catch let problem as HikeBoxProblem {
                // The others would fail in the same way.
                return Task.isCancelled ? nil : problem
            } catch {
                // Only this file can't be read or changed now.
                problem = .notNow
            }
        }
        return problem
    }

    private func put(_ body: Data, as name: String) async -> HikeBoxProblem? {
        do throws(HikeBoxProblem) {
            try await box.put(body, as: name)
            return nil
        } catch {
            return error
        }
    }
}
