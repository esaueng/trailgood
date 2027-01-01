// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    import Foundation
    import Synchronization

    /// The service of TrailGood that takes and gives routes, `share/` in this repository, and no other address. As with hikes there are no
    /// cookies, and the headers are the same for everyone, but for the session of a hiker who has signed in to publish.
    public final class WebRouteBox: RouteBox {
        static let base = URL(string: "https://share.trailgood.app/v1/")!
        /// Bytes of an answer, unpacked. All but the list are short: the longest says how 20 routes stand.
        static let longest = 64 * 1024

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

        public func list() async throws(RouteBoxProblem) -> Data { try await ask("routes", atMost: RouteList.largest) }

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
            _ path: String, _ body: [String: any Sendable]? = nil, as account: String? = nil,
            atMost limit: Int = WebRouteBox.longest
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
            let (data, status): (Data, Int)
            do { (data, status) = try await Answer(atMost: limit).of(session.dataTask(with: request)) } catch {
                throw Self.neverLeft.contains((error as? URLError)?.code ?? .unknown) ? .noConnection : .notNow
            }
            struct Refusal: Decodable { var error: String }
            let word = (try? JSONDecoder().decode(Refusal.self, from: data))?.error
            switch status {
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

    /// Takes one answer as it comes, and stops as soon as it is longer than it may be: with gzip, a small one can become any size here.
    private final class Answer: NSObject, URLSessionDataDelegate {
        private struct State {
            var data = Data()
            var status = 0
            var end: CheckedContinuation<(Data, Int), any Error>?
            /// One that is stopped right away ends before anybody waits for it.
            var result: Result<(Data, Int), any Error>?
        }
        private let limit: Int
        private let state = Mutex(State())

        init(atMost limit: Int) { self.limit = limit }

        func of(_ task: URLSessionDataTask) async throws -> (Data, Int) {
            task.delegate = self
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { end in
                    let result = state.withLock { state in
                        if state.result == nil { state.end = end }
                        return state.result
                    }
                    if let result { end.resume(with: result) } else { task.resume() }
                }
            } onCancel: {
                task.cancel()
            }
        }

        /// It goes to this address and nowhere else, whatever that says.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            state.withLock { $0.status = (response as? HTTPURLResponse)?.statusCode ?? 0 }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let isTooLong = state.withLock { state in
                // What says why something isn't there is short too.
                let most = state.status == 200 ? limit : min(limit, WebRouteBox.longest)
                guard state.data.count + data.count <= most else {
                    state.data = Data()
                    return true
                }
                state.data.append(data)
                return false
            }
            if isTooLong { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let (end, result) = state.withLock { state in
                let result = error.map { Result.failure($0) } ?? .success((state.data, state.status))
                state.result = result
                defer { state.end = nil }
                return (state.end, result)
            }
            end?.resume(with: result)
        }
    }
#endif
