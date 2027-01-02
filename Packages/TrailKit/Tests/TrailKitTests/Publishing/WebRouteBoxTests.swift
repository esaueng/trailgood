import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct WebRouteBoxTests {
    private let proof = SignInProof(token: "token", nonce: .init(), code: "code", user: "me")

    /// What one request says, and all of its headers.
    private func request(
        answer: String = "204 No Content", _ body: String = "", _ ask: (WebRouteBox) async throws -> Void
    ) async throws -> (line: String, headers: [String: String], body: [String: Any]) {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock {
            $0 = "HTTP/1.1 \(answer)\r\nSet-Cookie: who=you; Path=/\r\nContent-Length: \(body.utf8.count)"
        }
        // The server of the tests only has a head, and ends it itself.
        if !body.isEmpty { server.body.withLock { $0 = Data(body.utf8) } }
        try await ask(WebRouteBox(base: server.base.deletingLastPathComponent()))
        #expect(server.got.count == 1)
        let parts = try #require(server.got.first).components(separatedBy: "\r\n\r\n")
        var head = parts[0].components(separatedBy: "\r\n")
        let line = head.removeFirst()
        let headers = head.map {
            $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let sent = try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any]
        return (
            line,
            Dictionary(uniqueKeysWithValues: headers.map { ($0[0].lowercased(), $0[1]) })
                .filter { !["host", "content-length"].contains($0.key) }, sent ?? [:]
        )
    }

    private static let plain = [
        "user-agent": "TrailGood", "accept": "*/*", "accept-language": "en", "accept-encoding": "gzip",
        "connection": "keep-alive", "cache-control": "no-cache",
    ]
    private static func sending(_ session: String? = nil) -> [String: String] {
        var headers = plain
        headers["content-type"] = "application/json"
        headers["authorization"] = session.map { "Bearer \($0)" }
        return headers
    }

    @Test func theAddressIsOurOwn() {
        #expect(WebRouteBox.base.absoluteString == "https://share.trailgood.app/v1/")
    }

    /// The same for everybody, and the same each time.
    @Test func askingForTheListTellsNothing() async throws {
        let asked = try await request(answer: "200 OK", "{}") {
            let list = try await $0.list()
            #expect(list == Data("{}".utf8))
        }
        #expect(asked.line == "GET /v1/routes HTTP/1.1" && asked.headers == Self.plain)
    }

    @Test func aRouteIsSentWithNothingElse() async throws {
        let route = testRoute()
        let asked = try await request(answer: "201 Created") { try await $0.publish(route, as: "s") }
        #expect(asked.line == "POST /v1/routes HTTP/1.1" && asked.headers == Self.sending("s"))
        #expect(
            asked.body as NSDictionary == [
                "format": 1, "id": route.id, "name": route.name, "length": route.length, "line": route.line,
            ])
        let back = try await request { try await $0.takeBack("abc", as: "s") }
        #expect(back.line == "POST /v1/routes/take-back HTTP/1.1" && back.headers == Self.sending("s"))
        #expect(back.body as NSDictionary == ["format": 1, "id": "abc"])
    }

    /// Not even from somebody who is signed in.
    @Test func aReportSaysNotWhoItIsFrom() async throws {
        let asked = try await request { try await $0.report("abc", for: "closed") }
        #expect(asked.line == "POST /v1/routes/report HTTP/1.1" && asked.headers == Self.sending())
        #expect(asked.body as NSDictionary == ["format": 1, "id": "abc", "reason": "closed"])
    }

    @Test func signsInAndDeletesTheAccount() async throws {
        let signIn = try await request(answer: "200 OK", #"{"format":1,"session":"abc","later":1}"#) {
            let session = try await $0.signIn(proof)
            #expect(session == "abc")
        }
        #expect(signIn.line == "POST /v1/account/sign-in HTTP/1.1" && signIn.headers == Self.sending())
        // The code would be good for more than that, so it stays here.
        #expect(signIn.body as NSDictionary == ["format": 1, "token": "token", "nonce": proof.nonce])
        let delete = try await request(answer: "200 OK", #"{"format":1,"revoked":false}"#) {
            let isEnded = try await $0.deleteAccount(proof)
            #expect(!isEnded)
        }
        #expect(delete.line == "POST /v1/account/delete HTTP/1.1")
        #expect(delete.body as NSDictionary == ["format": 1, "token": "token", "nonce": proof.nonce, "code": "code"])
    }

    @Test func readsHowTheyStand() async throws {
        let text = """
            {"format":1,"blocked":false,"later":{},"routes":[{"id":"a","name":"One","state":"published","x":1},
            {"id":"b","state":"refused","reason":"closed"},{"id":"c","state":"new"}]}
            """
        let asked = try await request(answer: "200 OK", text) {
            let standing = try await $0.standing(as: "s")
            #expect(!standing.blocked && standing.routes.map(\.known) == [.published, .refused("closed"), .waiting])
        }
        #expect(asked.line == "GET /v1/account HTTP/1.1")
        #expect(asked.headers == Self.plain.merging(["authorization": "Bearer s"]) { $1 })
    }

    @Test(arguments: [
        ("400 Bad Request", "name", RouteBoxProblem.refused), ("401 Unauthorized", "signIn", .signIn),
        ("403 Forbidden", "blocked", .blocked), ("403 Forbidden", "notYours", .refused),
        ("409 Conflict", "tooMany", .tooMany), ("409 Conflict", "taken", .refused), ("410 Gone", "takenBack", .refused),
        ("413 Content Too Large", "tooLarge", .refused), ("404 Not Found", "", .notNow),
        ("405 Method Not Allowed", "", .notNow), ("429 Too Many Requests", "", .notNow),
        ("503 Service Unavailable", "", .notNow), ("500 Internal Server Error", "", .notNow),
    ])
    func knowsWhatWentWrong(status: String, word: String, problem: RouteBoxProblem) async throws {
        await #expect(throws: problem) {
            _ = try await request(answer: status, word.isEmpty ? "" : #"{"format":1,"error":"\#(word)"}"#) {
                try await $0.publish(testRoute(), as: "s")
            }
        }
    }

    /// Nobody gets the session who answers in its place.
    @Test func goesNowhereElse() async throws {
        let (server, other) = (try await Listener(), try await Listener())
        defer {
            server.stop()
            other.stop()
        }
        let elsewhere = other.base.absoluteString
        server.answer.withLock { $0 = "HTTP/1.1 307 Moved\r\nLocation: \(elsewhere)\r\nContent-Length: 0" }
        let box = WebRouteBox(base: server.base.deletingLastPathComponent())
        await #expect(throws: RouteBoxProblem.notNow) { try await box.publish(testRoute(), as: "s") }
        #expect(other.got.isEmpty)
    }

    /// Any server could send a small answer that becomes a huge one here.
    @Test func stopsAnAnswerThatIsTooLong() async throws {
        let server = try await Listener()
        defer { server.stop() }
        let box = WebRouteBox(base: server.base.deletingLastPathComponent())
        func give(_ text: Data, _ status: String = "200 OK") throws {
            let packed = try Gzip.compress(text)
            server.body.withLock { $0 = packed }
            server.answer.withLock {
                $0 = "HTTP/1.1 \(status)\r\nContent-Encoding: gzip\r\nContent-Length: \(packed.count)"
            }
        }
        func spaces(_ count: Int) -> Data { Data(repeating: 32, count: count) }
        let account = Data(#"{"blocked":false,"routes":[],"session":"s","revoked":true}"#.utf8)

        try give(spaces(RouteList.largest))
        #expect(try await box.list().count == RouteList.largest)
        try give(spaces(RouteList.largest + 1))
        await #expect(throws: RouteBoxProblem.notNow) { try await box.list() }
        try give(spaces(WebRouteBox.longest + 1), "503 Service Unavailable")
        await #expect(throws: RouteBoxProblem.notNow) { try await box.list() }

        try give(account + spaces(1000))
        #expect(try await box.standing(as: "s").routes.isEmpty)
        try give(account + spaces(WebRouteBox.longest))
        await #expect(throws: RouteBoxProblem.notNow) { try await box.standing(as: "s") }
        await #expect(throws: RouteBoxProblem.notNow) { try await box.signIn(proof) }
        await #expect(throws: RouteBoxProblem.notNow) { try await box.deleteAccount(proof) }
        await #expect(throws: RouteBoxProblem.notNow) { try await box.publish(testRoute(), as: "s") }
        await #expect(throws: RouteBoxProblem.notNow) { try await box.takeBack("a", as: "s") }
        await #expect(throws: RouteBoxProblem.notNow) { try await box.report("a", for: "closed") }
    }

    /// The longest answer that the service gives is well below the limit.
    @Test func theLongestAnswerFits() throws {
        let name = String(repeating: "\u{1F332}", count: PublishedRoute.longestName)
        let routes = (0..<20).map { _ in ["id": PublishedRoute.newID(), "name": name, "state": "published"] }
        let data = try JSONSerialization.data(withJSONObject: ["format": 1, "blocked": false, "routes": routes])
        #expect(data.count * 4 < WebRouteBox.longest)
    }

    /// A hike begins while it waits for an answer, or right before it asks.
    @Test(.timeLimit(.minutes(1)), arguments: [0, 200]) func aStoppedRequestEnds(after pause: Int) async throws {
        let server = try await Listener()
        defer { server.stop() }
        server.isSilent.withLock { $0 = true }
        let box = WebRouteBox(base: server.base.deletingLastPathComponent())
        let asking = Task { try await box.standing(as: "s") }
        if pause > 0 { try await Task.sleep(for: .milliseconds(pause)) }
        asking.cancel()
        await #expect(throws: RouteBoxProblem.notNow) { _ = try await asking.value }
    }

    @Test func knowsThatNothingLeft() async throws {
        let server = try await Listener()
        let base = server.base
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: RouteBoxProblem.noConnection) { _ = try await WebRouteBox(base: base).list() }
    }
}
