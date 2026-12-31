// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    import Foundation
    import Synchronization

    /// Gets the files from TrailGood's own address, and from nowhere else.
    ///
    /// The trailgood-data project copies every edition there. It is a name of our own, so the files can move to another
    /// server without a new version of the app, and which server that is doesn't matter: the index is signed.
    ///
    /// Each request says which file is wanted and which part of it. Nothing in it tells who asks: there are no cookies, no
    /// accounts and no identifiers, and what a phone would say by itself, such as its language and the version of iOS, is
    /// replaced by the same words for everyone.
    final class WebSource: NSObject, AssetSource {
        /// The only address for trails and maps. The index holds only the names of files.
        static let base = URL(string: "https://data.trailgood.app/app-files/")!
        /// The same place for the weather, which has an index of its own.
        static let weather = URL(string: "https://data.trailgood.app/weather/")!

        enum Kind {
            /// While the app is open.
            case foreground
            /// By iOS itself, also while the app is closed. `identifier` has to stay the same.
            case background(identifier: String)
        }

        private struct State {
            var tasks: [String: URLSessionDownloadTask] = [:]
            var waiting: [String: Waiting] = [:]
            /// What became of a file that has come, until its task ends.
            var results: [Int: Result<Void, any Error>] = [:]
            var hasAdopted = false
            /// iOS has told all it had to tell since it opened the app in the background.
            var events: [CheckedContinuation<Void, Never>] = []
            var hasToldAll = false
        }
        private struct Waiting {
            var end: CheckedContinuation<Void, any Error>
            var received: @Sendable (Int) -> Void
        }

        private let base: URL
        private let indexName: String
        private let parts: URL
        private let state = Mutex(State())
        private let gate = Gate()
        /// Set once, in `init`: it needs `self`.
        private(set) nonisolated(unsafe) var session: URLSession!

        init(_ kind: Kind, base: URL = WebSource.base, index: String = AppIndex.name, parts: URL) {
            (self.base, indexName, self.parts) = (base, index, parts)
            super.init()
            session = URLSession(configuration: Self.configuration(kind), delegate: self, delegateQueue: nil)
        }

        static func configuration(_ kind: Kind) -> URLSessionConfiguration {
            let configuration: URLSessionConfiguration
            switch kind {
            case .foreground:
                configuration = .ephemeral
                configuration.timeoutIntervalForRequest = 30
            case .background(let identifier):
                configuration = .background(withIdentifier: identifier)
                // The hiker waits for it, so not only at night on a charger.
                configuration.isDiscretionary = false
                configuration.sessionSendsLaunchEvents = true
            }
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
            configuration.httpMaximumConnectionsPerHost = 2
            configuration.httpAdditionalHeaders = headers
            return configuration
        }

        /// The same for everyone. Without these iOS sends its version and the languages of the phone.
        private static let headers = [
            "User-Agent": "TrailGood", "Accept": "*/*", "Accept-Language": "en",
            // The size and the hash are those of the file as it is.
            "Accept-Encoding": "identity",
        ]

        private func request(_ name: String) -> URLRequest {
            var request = URLRequest(url: base.appending(path: name))
            for (field, value) in Self.headers { request.setValue(value, forHTTPHeaderField: field) }
            request.httpShouldHandleCookies = false
            return request
        }

        /// Only the host that was asked.
        private func isAllowed(_ url: URL?) -> Bool {
            guard let url, let host = url.host() else { return false }
            return host == base.host() && url.scheme == base.scheme && url.port == base.port
        }

        private func check(_ response: URLResponse?, status: Int) throws(LibraryProblem) {
            guard let response = response as? HTTPURLResponse, isAllowed(response.url) else {
                throw .other("Not from TrailGood")
            }
            switch response.statusCode {
            case status: return
            case 404, 410: throw .missing(response.url?.lastPathComponent ?? "")
            case let code: throw .other("HTTP \(code)")
            }
        }

        // MARK: AssetSource

        func index() async throws -> Data {
            let (bytes, response) = try await session.bytes(for: request(indexName))
            try check(response, status: 200)
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                guard data.count <= AppIndex.largest else { throw LibraryProblem.notSigned }
            }
            return data
        }

        func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
            await adopt()
            // One that iOS already has goes on anyway.
            let isNew = state.withLock { $0.tasks[piece.key] == nil }
            if isNew { try await gate.enter() }
            defer { if isNew { gate.leave() } }
            do {
                try await wait(for: piece, received)
            } catch  where (error as? URLError)?.code == .cancelled {
                // iOS can stop a download too, such as when the hiker closes the app for good.
                throw Task.isCancelled ? CancellationError() : URLError(.networkConnectionLost)
            }
        }

        private func wait(for piece: AssetPiece, _ received: @escaping @Sendable (Int) -> Void) async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { end in
                    let onCellular = piece.mayUseCellular()
                    let (task, old) = state.withLock { state -> (URLSessionDownloadTask?, URLSessionDownloadTask?) in
                        guard !Task.isCancelled, state.waiting[piece.key] == nil else { return (nil, nil) }
                        state.waiting[piece.key] = Waiting(end: end, received: received)
                        // From before the app was closed. It has the permission from then.
                        let old = state.tasks[piece.key]
                        if let old, Self.isAsNow(old.originalRequest, onCellular) { return (old, nil) }
                        let task = session.downloadTask(with: request(for: piece, onCellular))
                        task.taskDescription = piece.key
                        state.tasks[piece.key] = task
                        return (task, old)
                    }
                    // When it ends, `tasks` has the new one, which goes on.
                    old?.cancel()
                    if let task { task.resume() } else { end.resume(throwing: URLError(.cancelled)) }
                }
            } onCancel: {
                state.withLock { $0.tasks[piece.key] }?.cancel()
            }
        }

        /// Whether a request has the permission that holds now.
        static func isAsNow(_ request: URLRequest?, _ onCellular: Bool) -> Bool {
            request?.allowsExpensiveNetworkAccess == onCellular && request?.allowsConstrainedNetworkAccess == onCellular
        }

        func setMost(_ pieces: Int?) { gate.setMost(pieces) }

        private func request(for piece: AssetPiece, _ onCellular: Bool) -> URLRequest {
            var request = request(piece.name)
            if !piece.isWhole {
                request.setValue(
                    "bytes=\(piece.range.lowerBound)-\(piece.range.upperBound - 1)", forHTTPHeaderField: "Range")
            }
            request.allowsExpensiveNetworkAccess = onCellular
            request.allowsConstrainedNetworkAccess = onCellular
            return request
        }

        func stopUnwaited() async {
            await adopt()
            let others = state.withLock { state in
                let others = state.tasks.filter { state.waiting[$0.key] == nil }
                for key in others.keys { state.tasks[key] = nil }
                return others.values
            }
            for task in others { task.cancel() }
        }

        func stop(except files: [String: Bool]) async {
            await adopt()
            let others = state.withLock { state in
                let others = state.tasks.filter { key, task in
                    guard let onCellular = files[FileFetch.key(of: URL(filePath: key))] else { return true }
                    return !Self.isAsNow(task.originalRequest, onCellular)
                }
                // So that asking for one of them again doesn't wait for a download that is about to end.
                for key in others.keys where state.waiting[key] == nil { state.tasks[key] = nil }
                return others.values
            }
            for task in others { task.cancel() }
        }

        /// Finds the downloads that went on while the app was closed.
        private func adopt() async {
            guard state.withLock({ !$0.hasAdopted }) else { return }
            let tasks = await session.allTasks
            state.withLock { state in
                guard !state.hasAdopted else { return }
                state.hasAdopted = true
                for case let task as URLSessionDownloadTask in tasks
                where task.state == .running || task.state == .suspended {
                    guard let key = task.taskDescription, state.tasks[key] == nil else { continue }
                    state.tasks[key] = task
                }
            }
        }

        /// Waits until iOS has told everything that happened while the app was closed, or the time for that is over.
        func events() async {
            await withTaskCancellationHandler {
                await waitForEvents()
            } onCancel: {
                urlSessionDidFinishEvents(forBackgroundURLSession: session)
            }
        }

        private func waitForEvents() async {
            await withCheckedContinuation { end in
                let isDone = state.withLock { state in
                    if !state.hasToldAll { state.events.append(end) }
                    // iOS can open the app like this more than once.
                    return exchange(&state.hasToldAll, with: false)
                }
                if isDone { end.resume() }
            }
        }

        func invalidate() { session.invalidateAndCancel() }
    }

    extension WebSource: URLSessionDownloadDelegate {
        /// Not called in the background, where iOS follows by itself. `check` then refuses what came from elsewhere.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(isAllowed(request.url) ? request : nil)
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            guard let key = downloadTask.taskDescription else { return }
            state.withLock { $0.waiting[key]?.received }?(Int(totalBytesWritten))
        }

        /// The file is gone when this returns, so it is taken at once, also when nobody waits for it yet.
        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
        ) {
            guard let key = downloadTask.taskDescription, key.wholeMatch(of: /[a-z0-9_\-]+\.[0-9]+/) != nil else {
                return
            }
            let isPart = downloadTask.originalRequest?.value(forHTTPHeaderField: "Range") != nil
            let result = Result {
                try check(downloadTask.response, status: isPart ? 206 : 200)
                let place = parts.appending(path: key)
                try? FileManager.default.removeItem(at: place)
                try FileManager.default.moveItem(at: location, to: place)
            }
            state.withLock { $0.results[downloadTask.taskIdentifier] = result }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            guard let key = task.taskDescription else { return }
            let (waiting, result) = state.withLock { state in
                let result = state.results.removeValue(forKey: task.taskIdentifier)
                // One that was cancelled can end after the same piece was asked for again.
                guard state.tasks[key] == nil || state.tasks[key] == task else { return (Waiting?.none, result) }
                state.tasks[key] = nil
                return (state.waiting.removeValue(forKey: key), result)
            }
            if let error {
                waiting?.end.resume(throwing: error)
            } else {
                waiting?.end.resume(with: result ?? .failure(LibraryProblem.other("No file")))
            }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            let events = state.withLock { state in
                state.hasToldAll = state.events.isEmpty
                return exchange(&state.events, with: [])
            }
            for event in events { event.resume() }
        }
    }

    private func exchange<Value>(_ value: inout Value, with new: Value) -> Value {
        defer { value = new }
        return value
    }
#endif
