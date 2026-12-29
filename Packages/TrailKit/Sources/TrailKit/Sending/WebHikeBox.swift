// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    import Foundation
    import Synchronization

    /// The service of TrailGood that takes hikes, `share/` in this repository, and no other address.
    ///
    /// A request has the line of the hike and nothing else. There are no cookies, no accounts and no identifiers, and what a
    /// phone would say by itself, such as its language and the version of iOS, is replaced by the same words for everyone.
    public final class WebHikeBox: HikeBox {
        static let base = URL(string: "https://share.trailgood.app/v1/hikes/")!

        private let base: URL
        private let session: URLSession

        public convenience init() { self.init(base: Self.base) }

        init(base: URL) {
            self.base = base
            // The same as for getting trails: nothing is kept, and the headers are fixed.
            session = URLSession(configuration: WebSource.configuration(.foreground))
        }

        public func put(_ body: Data, as name: String) async throws(HikeBoxProblem) {
            var request = URLRequest(url: base.appending(path: name))
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            switch try await status(of: request) {
            case 200, 201: return
            // 410 is for one that was taken back. That is never sent again under the same name.
            case 400, 409, 410, 413: throw .refused
            default: throw .notNow
            }
        }

        public func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
            var request = URLRequest(url: base.appending(path: name))
            request.httpMethod = "DELETE"
            request.setValue(key.hex, forHTTPHeaderField: "TrailGood-Key")
            guard try await status(of: request) == 204 else { throw .notNow }
        }

        /// What goes wrong before anything is sent.
        private static let neverLeft: Set<URLError.Code> = [
            .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive, .cannotFindHost,
            .dnsLookupFailed, .cannotConnectToHost,
        ]

        private func status(of request: URLRequest) async throws(HikeBoxProblem) -> Int {
            var request = request
            request.httpShouldHandleCookies = false
            let watch = RequestWatch()
            do {
                let (_, response) = try await session.data(for: request, delegate: watch)
                return (response as? HTTPURLResponse)?.statusCode ?? 0
            } catch {
                let neverLeft = !watch.hasSent && Self.neverLeft.contains((error as? URLError)?.code ?? .unknown)
                throw neverLeft ? .noConnection : .broken
            }
        }
    }

    private final class RequestWatch: NSObject, URLSessionTaskDelegate {
        private let task = Mutex<URLSessionTask?>(nil)
        /// Whether any of it has left, whatever the error says.
        var hasSent: Bool { task.withLock { $0?.countOfBytesSent ?? 0 } > 0 }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { self.task.withLock { $0 = task } }

        /// A hike goes to this address and nowhere else, whatever that says.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
#endif
