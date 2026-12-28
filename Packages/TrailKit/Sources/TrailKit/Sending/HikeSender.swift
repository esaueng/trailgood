import Foundation

/// Where hikes are sent: the service of TrailGood, or a stand-in for tests.
public protocol HikeBox: Sendable {
    /// - Parameter name: The SHA-256 of the key, which stays here.
    func put(_ body: Data, as name: String) async throws(HikeBoxProblem)
    /// Also when it isn't there.
    func remove(_ name: String, key: Data) async throws(HikeBoxProblem)
}

public enum HikeBoxProblem: Error, Sendable {
    /// The request never left the iPhone.
    case noConnection
    /// The connection broke, so nobody knows whether it has arrived.
    case broken
    /// The service is there, but can't take anything now.
    case notNow
    /// The service has looked at this hike and doesn't take it.
    case refused
}

/// Sends what waits, and takes back what the hiker wants back. It tries only when it is asked to: after a tap, and when the
/// app is opened.
public actor HikeSender {
    private let hikes: HikeStore
    private let sent: SentHikes
    private let box: any HikeBox
    private var last: Task<HikeBoxProblem?, Never>?

    public init(hikes: HikeStore, sent: SentHikes, box: any HikeBox) {
        (self.hikes, self.sent, self.box) = (hikes, sent, box)
    }

    /// One round after the other, so that a hike which is on its way has arrived before it is taken back.
    ///
    /// - Parameter mayConnect: Asked before each request. False during a hike.
    /// - Returns: Why something still waits. Nil when nothing does, or when it may not connect.
    @discardableResult
    public func run(mayConnect: @escaping @Sendable () async -> Bool) async -> HikeBoxProblem? {
        let before = last
        let round = Task {
            _ = await before?.value
            return await self.round(mayConnect)
        }
        last = round
        return await round.value
    }

    private func round(_ mayConnect: @Sendable () async -> Bool) async -> HikeBoxProblem? {
        // One can have been deleted right before the app was closed.
        if FileManager.default.fileExists(atPath: hikes.root.path) { try? sent.forget { !hikes.hasFolder($0) } }
        for entry in sent.entries {
            guard let key = entry.key, let name = entry.name, [.waiting, .takingBack].contains(entry.state) else {
                continue
            }
            guard await mayConnect() else { return nil }
            do {
                // As it is now, not as it was when the round began.
                if let (line, wasMaybeThere) = try sent.leaves(name) {
                    switch await put(line.body, as: name) {
                    case nil: try sent.arrived(name)
                    case .refused:
                        try sent.wasRefused(name)
                        continue
                    case .noConnection where !wasMaybeThere:
                        try sent.hasNotLeft(name)
                        return .noConnection
                    case let problem?: return problem
                    }
                }
                guard sent.entries.contains(where: { $0.name == name && $0.state == .takingBack }) else { continue }
                guard await mayConnect() else { return nil }
                try await box.remove(name, key: key)
                try sent.isGone(name)
            } catch {
                // The others would fail in the same way.
                return error as? HikeBoxProblem ?? .notNow
            }
        }
        return nil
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
