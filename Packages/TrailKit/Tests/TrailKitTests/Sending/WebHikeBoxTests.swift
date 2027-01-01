import Foundation
import Network
import Synchronization
import Testing

@testable import TrailKit

/// A server on this computer that writes down every byte it gets.
final class Listener: Sendable {
    let requests = Mutex<[String]>([])
    let answer = Mutex("HTTP/1.1 201 Created\r\nContent-Length: 0")
    /// What comes after that, as long as `answer` says.
    let body = Mutex(Data())
    /// It keeps the connection for the next request, takes that one, and is gone before it answers.
    let breaksDown = Mutex(false)
    /// It takes a request and never answers.
    let isSilent = Mutex(false)
    /// How many connections were closed from the other side.
    let closed = Mutex(0)
    private let listener: NWListener
    /// Not a global one: other tests can keep all threads of those busy until a request has waited too long.
    private let queue = DispatchQueue(label: "Listener")
    var base: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/v1/hikes/")! }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            read(connection, Data())
        }
        listener.start(queue: queue)
        for _ in 0..<500 where listener.port?.rawValue ?? 0 == 0 { try await Task.sleep(for: .milliseconds(10)) }
    }

    var got: [String] { requests.withLock { $0 } }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
            guard let self, error == nil, let data else {
                self?.closed.withLock { $0 += 1 }
                return connection.cancel()
            }
            let all = before + data
            let text = String(decoding: all, as: UTF8.self)
            guard let end = text.range(of: "\r\n\r\n") else { return self.read(connection, all) }
            let length = text.firstMatch(of: /(?i)content-length: (\d+)/).flatMap { Int($0.1) } ?? 0
            guard text[end.upperBound...].utf8.count >= length else { return self.read(connection, all) }
            self.requests.withLock { $0.append(text) }
            if self.isSilent.withLock({ $0 }) { return self.read(connection, Data()) }
            let answer = self.answer.withLock { $0 }
            if self.breaksDown.withLock({ $0 }) {
                if self.got.count > 1 {
                    self.listener.cancel()
                    return connection.forceCancel()
                }
                return connection.send(
                    content: Data("\(answer)\r\n\r\n".utf8),
                    completion: .contentProcessed { _ in self.read(connection, Data()) })
            }
            connection.send(
                content: Data("\(answer)\r\nConnection: close\r\n\r\n".utf8) + self.body.withLock { $0 },
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

struct WebHikeBoxTests {
    private let name = String(repeating: "ab", count: 32)
    private let line = HikeLine([[at(0, 0), at(500, 0)]])

    @Test func theAddressIsOurOwn() {
        #expect(WebHikeBox.base.absoluteString == "https://share.trailgood.app/v1/hikes/")
    }

    @Test func aRequestTellsNothingButTheLine() async throws {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock { $0 = "HTTP/1.1 201 Created\r\nSet-Cookie: who=you; Path=/\r\nContent-Length: 0" }
        let box = WebHikeBox(base: server.base)
        try await box.put(line.body, as: name)
        try await box.put(line.body, as: name)
        let requests = server.got
        #expect(requests.count == 2)
        for request in requests {
            let parts = request.components(separatedBy: "\r\n\r\n")
            #expect(parts[1] == String(decoding: line.body, as: UTF8.self))
            var head = parts[0].components(separatedBy: "\r\n")
            #expect(head.removeFirst() == "PUT /v1/hikes/\(name) HTTP/1.1")
            // All of them, so that a new one is noticed.
            let headers = Dictionary(
                uniqueKeysWithValues: head.map { line in
                    let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    return (parts[0].lowercased(), parts[1])
                })
            #expect(
                headers.filter { $0.key != "host" } == [
                    "user-agent": "TrailGood", "accept": "*/*", "accept-language": "en", "accept-encoding": "identity",
                    "connection": "keep-alive", "cache-control": "no-cache", "content-type": "application/json",
                    "content-length": "\(line.body.count)",
                ])
        }
    }

    @Test func takesBackWithTheKey() async throws {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock { $0 = "HTTP/1.1 204 No Content" }
        try await WebHikeBox(base: server.base).remove(name, key: Data([1, 171]))
        let request = try #require(server.got.first)
        #expect(request.hasPrefix("DELETE /v1/hikes/\(name) HTTP/1.1\r\n"))
        #expect(request.lowercased().contains("\r\ntrailgood-key: 01ab\r\n"))
    }

    @Test(arguments: [
        ("400 Bad Request", HikeBoxProblem.refused), ("413 Content Too Large", .refused), ("409 Conflict", .refused),
        ("410 Gone", .refused),
        ("429 Too Many Requests", .notNow), ("503 Service Unavailable", .notNow), ("404 Not Found", .notNow),
    ])
    func knowsWhatWentWrong(status: String, problem: HikeBoxProblem) async throws {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock { $0 = "HTTP/1.1 \(status)\r\nContent-Length: 0" }
        await #expect(throws: problem) { try await WebHikeBox(base: server.base).put(line.body, as: name) }
    }

    @Test func aHikeGoesNowhereElse() async throws {
        let (server, other) = (try await Listener(), try await Listener())
        defer {
            server.stop()
            other.stop()
        }
        let elsewhere = other.base.absoluteString
        server.answer.withLock { $0 = "HTTP/1.1 307 Moved\r\nLocation: \(elsewhere)\r\nContent-Length: 0" }
        await #expect(throws: HikeBoxProblem.notNow) {
            try await WebHikeBox(base: server.base).put(line.body, as: name)
        }
        #expect(other.got.isEmpty)
    }

    /// iOS asks once more by itself when a connection breaks, and what it says then is about that second time.
    @Test func knowsThatTheLineMayHaveArrived() async throws {
        for _ in 0..<5 {
            let server = try await Listener()
            server.breaksDown.withLock { $0 = true }
            let box = WebHikeBox(base: server.base)
            try await box.put(line.body, as: name)
            await #expect(throws: HikeBoxProblem.broken) { try await box.put(line.body, as: name) }
            #expect(server.got.count == 2)
        }
    }

    @Test func knowsThatNothingLeft() async throws {
        let server = try await Listener()
        let base = server.base
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: HikeBoxProblem.noConnection) { try await WebHikeBox(base: base).put(line.body, as: name) }
    }
}
