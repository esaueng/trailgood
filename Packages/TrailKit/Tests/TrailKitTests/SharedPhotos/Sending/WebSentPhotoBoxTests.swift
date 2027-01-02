import Foundation
import Testing

@testable import TrailKit

struct WebSentPhotoBoxTests {
    private static let photo = PhotoForOthers(
        trail: "aspen-trail", at: Coordinate(latitude: 44.760_123, longitude: -85.740_198), month: "2026-12",
        picture: Data([0xFF, 0xD8, 0xFF, 1, 2, 3]))

    private func request(
        answer: String = "204 No Content", _ body: String = "", _ ask: (WebSentPhotoBox) async throws -> Void
    ) async throws -> (line: String, headers: [String: String], body: [String: Any]) {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock {
            $0 = "HTTP/1.1 \(answer)\r\nSet-Cookie: who=you; Path=/\r\nContent-Length: \(body.utf8.count)"
        }
        if !body.isEmpty { server.body.withLock { $0 = Data(body.utf8) } }
        try await ask(WebSentPhotoBox(base: server.base.deletingLastPathComponent()))
        #expect(server.got.count == 1)
        let parts = try #require(server.got.first).components(separatedBy: "\r\n\r\n")
        var head = parts[0].components(separatedBy: "\r\n")
        let line = head.removeFirst()
        let headers = head.map {
            $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return (
            line,
            Dictionary(uniqueKeysWithValues: headers.map { ($0[0].lowercased(), $0[1]) })
                .filter { !["host", "content-length"].contains($0.key) },
            (try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any]) ?? [:]
        )
    }

    private static let plain = [
        "user-agent": "TrailGood", "accept": "*/*", "accept-language": "en", "accept-encoding": "gzip",
        "connection": "keep-alive", "cache-control": "no-cache", "authorization": "Bearer s",
    ]
    private static let sending = plain.merging(["content-type": "application/json"]) { $1 }

    /// Nothing but what the contract says: no day, no place of the hiker, and nothing about the phone.
    @Test func aPhotoIsSentWithNothingElse() async throws {
        let asked = try await request(answer: "201 Created") { try await $0.send(Self.photo, asked: 1, as: "s") }
        #expect(asked.line == "POST /v1/photos HTTP/1.1" && asked.headers == Self.sending)
        #expect(
            asked.body as NSDictionary == [
                "format": 1, "id": Self.photo.id, "trail": "aspen-trail", "at": [44.7601, -85.7402], "month": "2026-12",
                "asked": 1, "picture": "/9j/AQID",
            ])
        #expect(Self.photo.id.wholeMatch(of: /[0-9a-f]{32}/) != nil)
    }

    /// Numbers such as 44.760100000000001 would be refused.
    @Test func thePlaceHasFourDecimalsAsText() throws {
        for step in 0..<3000 {
            let place = Coordinate(latitude: 41.7 + Double(step) * 0.000_21, longitude: -90.1 + Double(step) * 0.000_37)
            let photo = PhotoForOthers(trail: "a", at: place, month: "2026-12", picture: Data([1]))
            let text = String(decoding: try photo.body(asked: 1), as: UTF8.self)
            guard text.contains(/"at":\[\d\d(\.\d{1,4})?,-\d\d(\.\d{1,4})?\]/) else {
                Issue.record("\(text)")
                return
            }
        }
    }

    @Test func theLargestOneFits() throws {
        var photo = Self.photo
        photo.picture = Data(repeating: 0xFF, count: ReadyPhoto.heaviest)
        #expect(photo.isComplete)
        #expect(try photo.body(asked: 1).count < 1_400_000)
        photo.picture.append(1)
        #expect(!photo.isComplete)
    }

    @Test func takesBackAndAsks() async throws {
        let back = try await request { try await $0.takeBack("abc", as: "s") }
        #expect(back.line == "POST /v1/photos/take-back HTTP/1.1" && back.headers == Self.sending)
        #expect(back.body as NSDictionary == ["format": 1, "id": "abc"])
        let text = """
            {"format":1,"blocked":false,"routes":[{"id":"r"}],"photos":[{"id":"a","state":"published","x":1},
            {"id":"b","state":"refused","reason":"person"},{"id":"c","state":"new"},{"id":"d","state":"hidden"},
            {"id":"e","state":"refused"}]}
            """
        let asked = try await request(answer: "200 OK", text) {
            let standing = try await $0.standing(as: "s")
            #expect(
                standing.photos?.map(\.known) == [
                    .published, .refused("person"), .waiting, .hidden, .refused("other"),
                ])
        }
        #expect(asked.line == "GET /v1/account HTTP/1.1" && asked.headers == Self.plain)
    }

    @Test(arguments: [
        ("400 Bad Request", "picture", SentPhotoProblem.refused), ("400 Bad Request", "place", .refused),
        ("401 Unauthorized", "signIn", .signIn), ("403 Forbidden", "blocked", .blocked),
        ("403 Forbidden", "notYours", .refused), ("409 Conflict", "tooMany", .tooMany), ("409 Conflict", "ask", .ask),
        ("409 Conflict", "taken", .refused), ("410 Gone", "takenBack", .refused),
        ("413 Content Too Large", "tooLarge", .refused), ("404 Not Found", "", .notNow),
        ("429 Too Many Requests", "", .notNow), ("503 Service Unavailable", "", .notNow),
    ])
    func knowsWhatWentWrong(status: String, word: String, problem: SentPhotoProblem) async throws {
        await #expect(throws: problem) {
            _ = try await request(answer: status, word.isEmpty ? "" : #"{"format":1,"error":"\#(word)"}"#) {
                try await $0.send(Self.photo, asked: 1, as: "s")
            }
        }
    }

    @Test func goesNowhereElse() async throws {
        let (server, other) = (try await Listener(), try await Listener())
        defer {
            server.stop()
            other.stop()
        }
        let elsewhere = other.base.absoluteString
        server.answer.withLock { $0 = "HTTP/1.1 307 Moved\r\nLocation: \(elsewhere)\r\nContent-Length: 0" }
        let box = WebSentPhotoBox(base: server.base.deletingLastPathComponent())
        await #expect(throws: SentPhotoProblem.notNow) { try await box.send(Self.photo, asked: 1, as: "s") }
        #expect(other.got.isEmpty)
    }

    @Test func knowsThatNothingLeft() async throws {
        let server = try await Listener()
        let base = server.base
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: SentPhotoProblem.noConnection) {
            try await WebSentPhotoBox(base: base).send(Self.photo, asked: 1, as: "s")
        }
    }

    /// 100 photos are the most that the service keeps of one account, and 20 routes.
    @Test func theLongestAnswerFits() throws {
        let photos = (0..<100).map { _ in ["id": PhotoForOthers.newID(), "state": "refused", "reason": "advertising"] }
        let name = String(repeating: "\u{1F332}", count: PublishedRoute.longestName)
        let routes = (0..<20).map { _ in ["id": PublishedRoute.newID(), "name": name, "state": "published"] }
        let data = try JSONSerialization.data(
            withJSONObject: ["format": 1, "blocked": false, "routes": routes, "photos": photos])
        #expect(data.count * 3 < WebSentPhotoBox.longest)
        // The part of the app that asks for the routes gets the same answer.
        #expect(data.count < WebRouteBox.longest)
    }
}
