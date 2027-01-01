// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    import Foundation

    /// The service of TrailGood that takes and gives routes, `share/` in this repository, and no other address. As with hikes there are no
    /// cookies, and the headers are the same for everyone, but for the session of a hiker who has signed in to publish.
    public final class WebRouteBox: RouteBox {
        static let base = URL(string: "https://share.trailgood.app/v1/")!

        private let base: URL
        private let session: URLSession

        public convenience init() { self.init(base: Self.base) }

        init(base: URL) {
            self.base = base
            let configuration = WebSource.configuration(.foreground)
            // Unlike the files with maps, which are checked as they are, the list gets to half of its size on the way.
            configuration.httpAdditionalHeaders?["Accept-Encoding"] = "gzip"
            session = URLSession(configuration: configuration)
        }

        public func list() async throws(RouteBoxProblem) -> Data { try await ask("routes") }

        public func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String {
            struct Answer: Decodable { var session: String }
            let answer: Answer = try read(
                try await ask("account/sign-in", ["token": proof.token, "nonce": proof.nonce]))
            return answer.session
        }

        public func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem) {
            _ = try await ask(
                "routes", ["id": route.id, "name": route.name, "length": route.length, "line": route.line], as: session)
        }

        public func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem) {
            _ = try await ask("routes/take-back", ["id": id], as: session)
        }

        public func standing(as session: String) async throws(RouteBoxProblem) -> Standing {
            try read(try await ask("account", as: session))
        }

        public func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem) {
            _ = try await ask("routes/report", ["id": id, "reason": reason])
        }

        public func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
            struct Answer: Decodable { var revoked: Bool }
            let answer: Answer = try read(
                try await ask(
                    "account/delete", ["token": proof.token, "nonce": proof.nonce, "code": proof.code]))
            return answer.revoked
        }

        private func read<Answer: Decodable>(_ data: Data) throws(RouteBoxProblem) -> Answer {
            do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw .notNow }
        }

        /// - Parameter body: What to send. Nil to only ask.
        private func ask(
            _ path: String, _ body: [String: any Sendable]? = nil, as account: String? = nil
        ) async throws(RouteBoxProblem) -> Data {
            var request = URLRequest(url: base.appending(path: path))
            request.httpShouldHandleCookies = false
            if let body {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let body = body.merging(["format": 1]) { $1 }
                request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            }
            if let account { request.setValue("Bearer \(account)", forHTTPHeaderField: "Authorization") }
            let (data, response): (Data, URLResponse)
            do { (data, response) = try await session.data(for: request, delegate: NoRedirect()) } catch {
                throw Self.neverLeft.contains((error as? URLError)?.code ?? .unknown) ? .noConnection : .notNow
            }
            struct Refusal: Decodable { var error: String }
            let word = (try? JSONDecoder().decode(Refusal.self, from: data))?.error
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200, 201, 204: return data
            case 401: throw .signIn
            case 403: throw word == "blocked" ? .blocked : .refused
            case 409 where word == "tooMany": throw .tooMany
            case 400, 409, 410, 413: throw .refused
            default: throw .notNow
            }
        }

        private static let neverLeft: Set<URLError.Code> = [
            .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive, .cannotFindHost,
            .dnsLookupFailed, .cannotConnectToHost,
        ]
    }

    /// It goes to this address and nowhere else, whatever that says.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
#endif
