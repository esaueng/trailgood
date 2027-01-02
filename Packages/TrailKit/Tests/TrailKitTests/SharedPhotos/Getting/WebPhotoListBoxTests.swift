import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct WebPhotoListBoxTests {
    private static let plain = [
        "user-agent": "TrailGood", "accept": "*/*", "accept-language": "en", "accept-encoding": "gzip",
        "connection": "keep-alive", "cache-control": "no-cache",
    ]

    /// What one request says, and all of its headers.
    private func request(
        answer: String = "200 OK", _ body: Data = Data(), _ ask: (WebPhotoListBox) async throws -> Void
    ) async throws -> (line: String, headers: [String: String], body: String) {
        let server = try await Listener()
        defer { server.stop() }
        server.answer.withLock {
            $0 = "HTTP/1.1 \(answer)\r\nSet-Cookie: who=you; Path=/\r\nContent-Length: \(body.count)"
        }
        server.body.withLock { $0 = body }
        try await ask(WebPhotoListBox(base: server.base.deletingLastPathComponent()))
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
                .filter { !["host", "content-length"].contains($0.key) }, parts[1]
        )
    }

    private func photo(of data: Data) throws -> ListedPhoto {
        try #require(try PhotoList.read(photoList([photoEntry(photoID(10), of: data)])).first)
    }

    /// The same for everybody, and the same each time.
    @Test func askingTellsNothing() async throws {
        let list = try await request(Data("{}".utf8)) {
            let list = try await $0.list()
            #expect(list == Data("{}".utf8))
        }
        #expect(list.line == "GET /v1/photos HTTP/1.1" && list.headers == Self.plain && list.body.isEmpty)
        let picture = Data("picture".utf8)
        let photo = try photo(of: picture)
        let asked = try await request(picture) {
            let got = try await $0.picture(of: photo)
            #expect(got == picture)
        }
        #expect(asked.line == "GET /v1/photos/picture/\(photoID(10)) HTTP/1.1" && asked.headers == Self.plain)
    }

    @Test func aReportSaysNotWhoItIsFrom() async throws {
        let asked = try await request(answer: "204 No Content") { try await $0.report("abc", for: "person") }
        var headers = Self.plain
        headers["content-type"] = "application/json"
        #expect(asked.line == "POST /v1/photos/report HTTP/1.1" && asked.headers == headers)
        #expect(asked.body == #"{"format":1,"id":"abc","reason":"person"}"#)
    }

    @Test(arguments: [
        ("404 Not Found", RouteBoxProblem.refused), ("410 Gone", .refused), ("400 Bad Request", .refused),
        ("401 Unauthorized", .notNow), ("429 Too Many Requests", .notNow), ("503 Service Unavailable", .notNow),
        ("302 Found", .notNow),
    ])
    func knowsWhatWentWrong(status: String, problem: RouteBoxProblem) async throws {
        let photo = try photo(of: Data([1]))
        await #expect(throws: problem) {
            _ = try await request(answer: status) { _ = try await $0.picture(of: photo) }
        }
    }

    /// Not more than the list says, whatever the server sends.
    @Test func stopsAnAnswerThatIsTooLong() async throws {
        let server = try await Listener()
        defer { server.stop() }
        let box = WebPhotoListBox(base: server.base.deletingLastPathComponent())
        func give(_ count: Int) throws {
            let packed = try Gzip.compress(Data(repeating: 32, count: count))
            server.body.withLock { $0 = packed }
            server.answer.withLock {
                $0 = "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: \(packed.count)"
            }
        }
        try give(PhotoList.largest)
        #expect(try await box.list().count == PhotoList.largest)
        try give(PhotoList.largest + 1)
        await #expect(throws: RouteBoxProblem.notNow) { try await box.list() }
        let photo = try photo(of: Data(repeating: 32, count: 5000))
        try give(5000)
        #expect(try await box.picture(of: photo).count == 5000)
        try give(5001)
        await #expect(throws: RouteBoxProblem.notNow) { try await box.picture(of: photo) }
    }

    @Test func knowsThatNothingLeft() async throws {
        let server = try await Listener()
        let base = server.base
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: RouteBoxProblem.noConnection) { _ = try await WebPhotoListBox(base: base).list() }
    }
}
