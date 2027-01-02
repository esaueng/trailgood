// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    import Foundation

    /// The service of TrailGood that takes photos, `share/` in this repository, and no other address. By the rules of `WebRouteBox`.
    public final class WebSentPhotoBox: SentPhotoBox {
        /// Bytes of an answer. The longest says how 100 photos stand.
        static let longest = 64 * 1024

        private let base: URL
        private let session: URLSession

        public convenience init() { self.init(base: WebRouteBox.base) }

        init(base: URL) {
            self.base = base
            let configuration = WebSource.configuration(.foreground)
            configuration.httpAdditionalHeaders?["Accept-Encoding"] = "gzip"
            // A megabyte takes a while where the signal is weak.
            configuration.timeoutIntervalForRequest = 60
            session = URLSession(configuration: configuration)
        }

        public func send(
            _ photo: PhotoForOthers, asked: Int, as session: String
        ) async throws(SentPhotoProblem) {
            guard let body = try? photo.body(asked: asked) else { throw .refused }
            _ = try await ask("photos", body, as: session)
        }

        public func takeBack(_ id: PhotoForOthers.ID, as session: String) async throws(SentPhotoProblem) {
            let body: [String: any Sendable] = ["format": 1, "id": id]
            _ = try await ask(
                "photos/take-back", try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys), as: session
            )
        }

        public func standing(as session: String) async throws(SentPhotoProblem) -> PhotoStanding {
            let data = try await ask("account", nil, as: session)
            do { return try JSONDecoder().decode(PhotoStanding.self, from: data) } catch { throw .notNow }
        }

        /// - Parameter body: What to send. Nil to only ask.
        private func ask(_ path: String, _ body: Data?, as account: String) async throws(SentPhotoProblem) -> Data {
            var request = URLRequest(url: base.appending(path: path))
            request.httpShouldHandleCookies = false
            if let body {
                (request.httpMethod, request.httpBody) = ("POST", body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            request.setValue("Bearer \(account)", forHTTPHeaderField: "Authorization")
            let (data, status): (Data, Int)
            do { (data, status) = try await WebAnswer(atMost: Self.longest).of(session.dataTask(with: request)) } catch
            {
                throw WebRouteBox.neverLeft.contains((error as? URLError)?.code ?? .unknown) ? .noConnection : .notNow
            }
            struct Refusal: Decodable { var error: String }
            let word = (try? JSONDecoder().decode(Refusal.self, from: data))?.error
            switch status {
            case 200, 201, 204: return data
            case 401: throw .signIn
            case 403: throw word == "blocked" ? .blocked : .refused
            case 409 where word == "tooMany": throw .tooMany
            case 409 where word == "ask": throw .ask
            case 400, 409, 410, 413: throw .refused
            default: throw .notNow
            }
        }
    }
#endif
