import Foundation
import Network
import Synchronization
import Testing

@testable import TrailKit

/// A web server on this computer that knows byte ranges, and keeps what it was asked.
final class LocalServer: Sendable {
    struct Request: Sendable {
        var path: String
        var headers: [String: String]
    }
    struct State {
        var files: [String: Data] = [:]
        /// Where a file is to be found instead.
        var moved: [String: String] = [:]
        /// Breaks the connection in the middle of the next answers.
        var breaks = 0
        var requests: [Request] = []
        /// Keeps the answers to the next requests until `release`.
        var holds = 0
        var held: [@Sendable () -> Void] = []
    }
    let state = Mutex(State())
    private let listener: NWListener

    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var base: URL { URL(string: "http://127.0.0.1:\(port)/files/")! }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        await withCheckedContinuation { ready in
            let once = Mutex(false)
            listener.stateUpdateHandler = { state in
                guard case .ready = state,
                    once.withLock({ was in
                        defer { was = true }; return !was
                    })
                else { return }
                ready.resume()
            }
            listener.start(queue: .global())
        }
    }

    func stop() { listener.cancel() }

    func release() {
        let held = state.withLock { state in
            defer { state.held = [] }
            return state.held
        }
        for answer in held { answer() }
    }

    /// Waits until it was asked so often.
    func wait(for requests: Int) async throws {
        try await waitUntil { state.withLock(\.requests.count) >= requests }
    }

    /// Waits until it holds so many answers back.
    func waitUntilHeld(_ answers: Int) async throws {
        try await waitUntil { state.withLock(\.held.count) >= answers }
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isDone, error in
            guard let self, error == nil, let data else { return connection.cancel() }
            let all = before + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                return isDone ? connection.cancel() : self.read(connection, all)
            }
            self.answer(connection, String(decoding: all[..<end.lowerBound], as: UTF8.self))
        }
    }

    private func answer(_ connection: NWConnection, _ text: String) {
        let lines = text.components(separatedBy: "\r\n")
        let path = String(lines[0].split(separator: " ")[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { headers[parts[0].lowercased()] = parts[1] }
        }
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        let (file, moved, isBroken) = state.withLock { state in
            state.requests.append(Request(path: path, headers: headers))
            let isBroken = state.breaks > 0 && state.files[name] != nil
            if isBroken { state.breaks -= 1 }
            return (state.files[name], state.moved[path], isBroken)
        }
        var head = "HTTP/1.1 404 Not Found\r\nContent-Length: 0"
        var body = Data()
        if let moved {
            head = "HTTP/1.1 302 Found\r\nLocation: \(moved)\r\nContent-Length: 0"
        } else if let file {
            // A cookie nobody asked for.
            head = "HTTP/1.1 200 OK\r\nSet-Cookie: who=you; Path=/\r\nContent-Length: \(file.count)"
            body = file
            if let range = headers["range"]?.dropFirst(6).split(separator: "-").compactMap({ Int($0) }),
                range.count == 2
            {
                body = Data(file[range[0]...min(range[1], file.count - 1)])
                head = """
                    HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(range[0])-\(range[1])/\(file.count)\r\n\
                    Content-Length: \(body.count)
                    """
            }
        }
        if isBroken { body = body.prefix(body.count / 2) }
        let content = Data("\(head)\r\nConnection: close\r\n\r\n".utf8) + body
        let send: @Sendable () -> Void = {
            connection.send(content: content, completion: .contentProcessed { _ in connection.cancel() })
        }
        let isHeld = state.withLock { state in
            guard state.holds > 0 else { return false }
            state.holds -= 1
            state.held.append(send)
            return true
        }
        if !isHeld { send() }
    }
}

@Suite(.serialized) struct WebSourceTests {
    private func start(_ edition: MadeUpEdition) async throws -> (LocalServer, Phone, Library, WebSource) {
        let server = try await LocalServer()
        server.state.withLock { $0.files = edition.files.merging([AppIndex.name: edition.index]) { $1 } }
        let phone = try Phone(.make { $0.number = 1 })
        var store = phone.store
        store.pieceSize = 1000
        let source = WebSource(.foreground, base: server.base, parts: store.parts)
        return (server, phone, Library(store: store, quick: source, slow: source), source)
    }

    @Test func theRequestsTellNothingAboutThePhone() async throws {
        let edition = try MadeUpEdition.make {
            $0.number = 2
            $0.closed = ["a"]
        }
        let (server, _, library, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        _ = try await library.open(isHiking: false)
        guard case .new = try await library.update() else { return #expect(Bool(false)) }
        try await library.getMap(of: "west", onCellular: true)
        #expect(await library.rest()["west"]?.files != nil)
        let requests = server.state.withLock(\.requests)
        // The index, one file that has changed, and two of four pieces.
        #expect(requests.count == 1 + 1 + 8)
        for request in requests {
            #expect(request.headers["user-agent"] == "TrailGood")
            #expect(request.headers["accept-language"] == "en")
            #expect(request.headers["accept-encoding"] == "identity")
            #expect(request.headers["accept"] == "*/*")
            // The same names for everyone, and no cookie though the server has set one.
            let known: Set = [
                "host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "range",
                "cache-control", "pragma",
            ]
            #expect(Set(request.headers.keys).isSubset(of: known), "\(request.headers)")
            #expect(!request.path.contains("?"))
        }
    }

    /// Its pieces have names that no region's have, and are kept all the same.
    @Test func aMapForTheWatchComes() async throws {
        let map = Data((0..<2500).map { UInt8(truncatingIfNeeded: $0) })
        let edition = try MadeUpEdition.make { ($0.number, $0.watch, $0.watchFiles) = (2, ["east": 1], ["east": map]) }
        let (server, _, library, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        _ = try await library.open(isHiking: false)
        guard case .new(let new) = try await library.update() else { return #expect(Bool(false)) }
        let place = try temporaryFolder().appending(path: "map")
        try await library.getWatchMap(#require(new.watchMaps.first).file.sha256, to: place)
        #expect(try Data(contentsOf: place) == map)
    }

    /// Not when it begins to wait for its turn: the switch can be turned meanwhile.
    @Test func eachRequestAsksForCellularWhenItIsMade() async throws {
        let edition = try MadeUpEdition.make()
        let (server, phone, _, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        source.setMost(1)
        try phone.store.prepare()
        let file = try #require(AppIndex(signed: edition.index, keys: [MadeUpEdition.key]).regions.first).basemap
        let sent = Mutex<[Int]>([])
        try await FileFetch(file: file, owner: "east", pieceSize: 1000).run(
            in: phone.store, from: source,
            mayUseCellular: {
                let requests = server.state.withLock(\.requests.count)
                sent.withLock { $0.append(requests) }
                return true
            }, received: { _ in })
        // Each after the one before had come.
        #expect(sent.withLock { $0 } == [0, 1, 2, 3])
    }

    /// A request as iOS hands it over when the app is opened again.
    private func earlier(_ piece: AssetPiece, onCellular: Bool, _ source: WebSource, _ server: LocalServer)
        -> URLSessionDownloadTask
    {
        var request = URLRequest(url: server.base.appending(path: piece.name))
        (request.allowsExpensiveNetworkAccess, request.allowsConstrainedNetworkAccess) = (onCellular, onCellular)
        let task = source.session.downloadTask(with: request)
        task.taskDescription = piece.key
        task.resume()
        return task
    }

    private func piece(_ start: String, of edition: MadeUpEdition, _ may: @escaping @Sendable () -> Bool) -> AssetPiece
    {
        let name = edition.name(start)
        return AssetPiece(
            name: name, range: 0..<edition.files[name]!.count, isWhole: true, key: "\(start).0", mayUseCellular: may)
    }

    @Test func anEarlierRequestIsReplacedWhenItMayNotUseCellularAnyMore() async throws {
        let edition = try MadeUpEdition.make()
        let (server, phone, _, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        try phone.store.prepare()
        server.state.withLock { $0.holds = 2 }
        let piece = piece("basemap-east", of: edition) { false }
        let old = earlier(piece, onCellular: true, source, server)
        try await server.wait(for: 1)
        async let new: Void = source.get(piece) { _ in }
        try await server.waitUntilHeld(2)
        // The end of the old one comes first, and isn't taken for that of the new one.
        try await waitUntil { old.state == .completed }
        server.release()
        try await new
        let place = phone.store.parts.appending(path: piece.key)
        #expect(try Data(contentsOf: place) == edition.files[piece.name])
        #expect((old.error as? URLError)?.code == .cancelled)
    }

    @Test func anEarlierRequestStaysWhenItIsAsNow() throws {
        var request = URLRequest(url: WebSource.base)
        for old in [true, false] {
            (request.allowsExpensiveNetworkAccess, request.allowsConstrainedNetworkAccess) = (old, old)
            for now in [true, false] { #expect(WebSource.isAsNow(request, now) == (old == now)) }
        }
        #expect(!WebSource.isAsNow(nil, false))
    }

    /// When the app opens. A map that waits for its turn asks for nothing yet, but what iOS has of it can go on.
    @Test func onlyWhatIsWantedAndAllowedGoesOn() async throws {
        let edition = try MadeUpEdition.make()
        let (server, _, _, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        server.state.withLock { $0.holds = 4 }
        var old: [String: URLSessionDownloadTask] = [:]
        for (name, onCellular) in [
            ("basemap-east", true), ("terrain-east", false), ("basemap-west", false), ("terrain-west", true),
        ] {
            old[name] = earlier(piece(name, of: edition) { onCellular }, onCellular: onCellular, source, server)
        }
        try await server.wait(for: 4)
        await source.stop(except: ["basemap-east": false, "terrain-east": false, "basemap-west": true])
        #expect(old.filter { $1.state == .running }.map(\.key) == ["terrain-east"])
    }

    @Test(arguments: [true, false]) func whatNobodyWaitsForCanBeStopped(isFirst: Bool) async throws {
        let edition = try MadeUpEdition.make()
        let (server, phone, _, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        try phone.store.prepare()
        server.state.withLock { $0.holds = 2 }
        let old = earlier(piece("terrain-west", of: edition) { true }, onCellular: true, source, server)
        try await server.wait(for: 1)
        // Right after the start, when nobody has looked yet what iOS still has.
        if isFirst { return try await check() }
        async let other: Void = source.get(piece("basemap-east", of: edition) { true }) { _ in }
        try await server.waitUntilHeld(2)
        try await check()
        server.release()
        // The one that is waited for goes on.
        try await other

        func check() async throws {
            await source.stopUnwaited()
            #expect(old.state == .canceling || old.state == .completed)
        }
    }

    /// Between the question and the request.
    @Test func whatIsCancelledWhileItAsksMakesNoRequest() async throws {
        let edition = try MadeUpEdition.make()
        let (server, phone, _, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        try phone.store.prepare()
        let piece = piece("basemap-east", of: edition) {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
        let task = Task { try await source.get(piece) { _ in } }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await source.session.allTasks.isEmpty)
        #expect(server.state.withLock(\.requests).isEmpty)
    }

    @Test func aBrokenConnectionLosesOnlyThePiece() async throws {
        let (server, _, library, source) = try await start(.make())
        defer {
            source.invalidate()
            server.stop()
        }
        _ = try await library.open(isHiking: false)
        server.state.withLock { $0.breaks = 1 }
        try await library.getMap(of: "east", onCellular: true)
        var map = try #require(await library.rest()["east"])
        // iOS may have asked for the rest by itself already.
        for _ in 0..<3 where map.files == nil {
            guard case .failed(.noConnection, _) = map.download else { return #expect(Bool(false), "\(map.download!)") }
            await library.goOn()
            map = try #require(await library.rest()["east"])
        }
        #expect(map.files != nil)
    }

    @Test func aFileThatIsNotThereIsSaidToBeMissing() async throws {
        let edition = try MadeUpEdition.make()
        let (server, _, library, source) = try await start(edition)
        defer {
            source.invalidate()
            server.stop()
        }
        _ = try await library.open(isHiking: false)
        let name = edition.name("terrain-east")
        server.state.withLock { $0.files[name] = nil }
        try await library.getMap(of: "east", onCellular: true)
        guard case .failed(.missing(name), _) = await library.rest()["east"]?.download else {
            return #expect(Bool(false))
        }
        server.state.withLock { $0.files[AppIndex.name] = nil }
        guard case .notNow = try await library.update() else { return #expect(Bool(false)) }
    }

    /// The server that was asked can't send the app on to another.
    @Test func itIsNotSentElsewhere() async throws {
        let edition = try MadeUpEdition.make { $0.number = 2 }
        let (server, _, library, source) = try await start(edition)
        let other = try await LocalServer()
        other.state.withLock { $0.files[AppIndex.name] = edition.index }
        defer {
            source.invalidate()
            server.stop()
            other.stop()
        }
        _ = try await library.open(isHiking: false)
        for elsewhere in [
            other.base.absoluteString, "https://example.com/", "https://github.com/", "https://data.trailgood.app/",
        ] {
            server.state.withLock { $0.moved["/files/\(AppIndex.name)"] = elsewhere + AppIndex.name }
            await #expect(throws: LibraryProblem.other("HTTP 302")) { try await library.update() }
        }
        #expect(other.state.withLock(\.requests).isEmpty)
        #expect(await library.edition?.number == 1)
    }

    @Test func onlySoManyAreLetInAtOnce() async throws {
        let gate = Gate()
        gate.setMost(2)
        let inside = Mutex(0)
        let tasks = (0..<6).map { _ in
            Task {
                try await gate.enter()
                inside.withLock { $0 += 1 }
            }
        }
        func wait(for count: Int) async throws {
            for _ in 0..<500 where inside.withLock({ $0 }) < count { try await Task.sleep(for: .milliseconds(2)) }
            try await Task.sleep(for: .milliseconds(20))
            #expect(inside.withLock { $0 } == count)
        }
        try await wait(for: 2)
        gate.leave()
        try await wait(for: 3)
        // One that has given up takes nobody's place.
        let last = Task { try await gate.enter() }
        last.cancel()
        await #expect(throws: CancellationError.self) { try await last.value }
        gate.setMost(nil)
        try await wait(for: 6)
        for task in tasks { try await task.value }
    }

    @Test func nothingIsKeptAboutTheHiker() {
        #expect(WebSource.base.absoluteString == "https://data.trailgood.app/app-files/")
        for kind in [WebSource.Kind.foreground, .background(identifier: "test")] {
            let configuration = WebSource.configuration(kind)
            #expect(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies)
            #expect(configuration.httpCookieAcceptPolicy == .never)
            #expect(configuration.urlCache == nil && configuration.urlCredentialStorage == nil)
        }
    }
}

/// Gives up after 10 seconds, so that a fault fails the test instead of holding up all of them.
private func waitUntil(_ isSo: () -> Bool) async throws {
    for _ in 0..<5_000 where !isSo() { try await Task.sleep(for: .milliseconds(2)) }
    guard isSo() else { throw URLError(.timedOut) }
}
