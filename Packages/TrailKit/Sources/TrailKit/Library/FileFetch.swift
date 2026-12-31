import Foundation
import Synchronization

/// Where the files of an edition come from.
protocol AssetSource: Sendable {
    /// `index-1.json` as it is now, never an older copy.
    func index() async throws -> Data

    /// Gets a piece of a file and leaves it, whole or not at all, in the folder for parts under `piece.key`. If the same
    /// piece is on its way already, also from before the app was closed, this waits for that one. `received` gets how
    /// much of it has come. Cancelling stops it.
    func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws

    /// Stops what is still on its way from before the app was closed, but for what these files still need: the keys of the
    /// files, and whether each may come over cellular now. What was asked for with another permission is stopped too.
    func stop(except files: [String: Bool]) async

    /// Stops what is still on its way from before the app was closed and that nobody has asked for again yet.
    func stopUnwaited() async

    /// How many pieces may be under way at the same time. Nil for all of them.
    func setMost(_ pieces: Int?)
}

extension AssetSource {
    func stopUnwaited() async {}
    func setMost(_ pieces: Int?) {}
}

/// Lets only so many in at the same time, in the order they came.
final class Gate: Sendable {
    private struct State {
        var most: Int?
        var inside = 0
        var waiting: [(id: UUID, enter: CheckedContinuation<Void, any Error>)] = []

        mutating func next() -> [CheckedContinuation<Void, any Error>] {
            let free = min(waiting.count, max(0, (most ?? .max) - inside))
            defer { waiting.removeFirst(free) }
            inside += free
            return waiting.prefix(free).map(\.enter)
        }
    }
    private let state = Mutex(State())

    func setMost(_ most: Int?) {
        let next = state.withLock { state in
            state.most = most
            return state.next()
        }
        for one in next { one.resume() }
    }

    func enter() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { enter in
                let next = state.withLock { state -> [CheckedContinuation<Void, any Error>]? in
                    // Cancelled before it could wait.
                    if Task.isCancelled { return nil }
                    state.waiting.append((id, enter))
                    return state.next()
                }
                guard let next else { return enter.resume(throwing: CancellationError()) }
                for one in next { one.resume() }
            }
        } onCancel: {
            let one = state.withLock { state in
                state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0).enter }
            }
            one?.resume(throwing: CancellationError())
        }
    }

    func leave() {
        let next = state.withLock { state in
            state.inside -= 1
            return state.next()
        }
        for one in next { one.resume() }
    }
}

struct AssetPiece: Sendable {
    /// Of the file on the server.
    var name: String
    var range: Range<Int>
    /// It is the whole file, so the server isn't asked for a part of it.
    var isWhole: Bool
    /// The name for it in the folder for parts.
    var key: String
    /// Whether it may come over a cellular connection. To be asked at the moment the request is made, as it can have waited
    /// for its turn.
    var mayUseCellular: @Sendable () -> Bool
}

/// Gets one file in pieces, each a request of its own. So a bad signal, a pause or closing the app never costs more than
/// the pieces under way.
struct FileFetch: Sendable, Hashable {
    let file: AppFile
    /// The owner of a map for the watch. No region can have this id.
    static let watch = "_watch"

    /// The region whose map it is, "state", or `watch`. Two that need the same file each get their own.
    let owner: String
    let pieceSize: Int

    var key: String { "\(owner)-\(file.sha256)" }
    /// The file that `url` is a part of.
    static func key(of url: URL) -> String { String(url.lastPathComponent.prefix { $0 != "." }) }

    private var count: Int { (file.bytes + pieceSize - 1) / pieceSize }

    private func piece(_ number: Int, mayUseCellular: @escaping @Sendable () -> Bool = { true }) -> AssetPiece {
        let start = number * pieceSize
        return AssetPiece(
            name: file.name, range: start..<min(start + pieceSize, file.bytes), isWhole: count == 1,
            key: "\(key).\(number)", mayUseCellular: mayUseCellular)
    }

    /// The pieces put together so far.
    private func whole(in store: LibraryStore) -> URL { store.parts.appending(path: "\(key).whole") }
    private func url(of piece: AssetPiece, in store: LibraryStore) -> URL { store.parts.appending(path: piece.key) }

    /// How many pieces are in `whole`. One that was cut off is still there by itself.
    private func joined(in store: LibraryStore) -> Int {
        guard let size = store.disk.size(of: whole(in: store)) else { return 0 }
        return size >= file.bytes ? count : size / pieceSize
    }

    /// How much of the file is on the phone, bytes.
    func received(in store: LibraryStore) -> Int {
        store.url(of: file) != nil ? file.bytes : receivedPieces(in: store)
    }

    /// The same without the others, as for `get`.
    func receivedPieces(in store: LibraryStore) -> Int {
        let joined = joined(in: store)
        return (joined..<count).reduce(min(joined * pieceSize, file.bytes)) { sum, number in
            let piece = piece(number)
            return sum + (store.disk.size(of: url(of: piece, in: store)) == piece.range.count ? piece.range.count : 0)
        }
    }

    /// Gets what is missing, checks the whole file and adds it to the others.
    func run(
        in store: LibraryStore, from source: some AssetSource,
        mayUseCellular: @escaping @Sendable () -> Bool = { true },
        received: @escaping @Sendable (Int) -> Void
    ) async throws {
        guard store.url(of: file) == nil else { return received(file.bytes) }
        try await store.add(
            file, from: get(in: store, from: source, mayUseCellular: mayUseCellular, received: received))
    }

    /// The same without the others, and without a look at whether it is among them. What was damaged is fetched once more from the
    /// beginning.
    /// - Returns: Where the whole file is, among the parts.
    func get(
        in store: LibraryStore, from source: some AssetSource, mayUseCellular: @escaping @Sendable () -> Bool,
        received: @escaping @Sendable (Int) -> Void
    ) async throws -> URL {
        for isLast in [false, true] {
            do {
                try await getPieces(in: store, from: source, mayUseCellular, received: received)
                try join(in: store)
                let whole = whole(in: store)
                guard store.disk.size(of: whole) == file.bytes, try store.disk.sha256(of: whole) == file.sha256 else {
                    throw LibraryProblem.damaged(file.name)
                }
                return whole
            } catch LibraryProblem.damaged(let name) {
                try removeParts(in: store)
                if isLast { throw LibraryProblem.damaged(name) }
            }
        }
        throw LibraryProblem.damaged(file.name)
    }

    private func getPieces(
        in store: LibraryStore, from source: some AssetSource, _ mayUseCellular: @escaping @Sendable () -> Bool,
        received: @escaping @Sendable (Int) -> Void
    ) async throws {
        let counter = Counter(receivedPieces(in: store), tell: received)
        let missing = (joined(in: store)..<count).map { piece($0, mayUseCellular: mayUseCellular) }.filter {
            store.disk.size(of: url(of: $0, in: store)) != $0.range.count
        }
        try await withThrowingTaskGroup { group in
            // All at once: the source decides how many go at the same time, and iOS can go on with the rest while the app
            // is closed.
            for piece in missing {
                group.addTask {
                    try await source.get(piece) { counter.set($0, for: piece.key) }
                    guard store.disk.size(of: url(of: piece, in: store)) == piece.range.count else {
                        throw LibraryProblem.damaged(file.name)
                    }
                    counter.set(piece.range.count, for: piece.key)
                }
            }
            try await group.waitForAll()
        }
    }

    /// Puts the pieces together. Each is removed only when it is in the whole for good.
    private func join(in store: LibraryStore) throws {
        for number in joined(in: store)..<count {
            let piece = piece(number)
            let url = url(of: piece, in: store)
            try store.disk.append(url, to: whole(in: store), at: piece.range.lowerBound)
            try store.disk.remove(url)
        }
    }

    func removeParts(in store: LibraryStore) throws {
        for url in store.disk.contents(of: store.parts) where Self.key(of: url) == key { try store.disk.remove(url) }
    }

    private final class Counter: Sendable {
        private let tell: @Sendable (Int) -> Void
        private let before: Int
        private let pieces = Mutex<[String: Int]>([:])

        init(_ before: Int, tell: @escaping @Sendable (Int) -> Void) {
            (self.before, self.tell) = (before, tell)
            tell(before)
        }

        func set(_ bytes: Int, for piece: String) {
            tell(
                before
                    + pieces.withLock { pieces in
                        pieces[piece] = bytes
                        return pieces.values.reduce(0, +)
                    })
        }
    }
}
