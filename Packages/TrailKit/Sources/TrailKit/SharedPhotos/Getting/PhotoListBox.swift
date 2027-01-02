import Foundation

/// Where the photos of other hikers come from: the service of TrailGood, or a stand-in for tests.
public protocol PhotoListBox: Sendable {
    /// The same for everybody.
    func list() async throws(RouteBoxProblem) -> Data
    /// Over Wi-Fi only, whatever else there is. `.refused` when it isn't on the list any more.
    func picture(of photo: ListedPhoto) async throws(RouteBoxProblem) -> Data
    func report(_ id: ListedPhoto.ID, for reason: String) async throws(RouteBoxProblem)
}

// Not on the watch: its app may not contain anything that could open a connection.
#if !os(watchOS)
    /// The same service as for routes, and no other address. It never says who asks, also not when the hiker has signed in to publish.
    public final class WebPhotoListBox: PhotoListBox {
        private let base: URL
        private let session: URLSession

        public convenience init() { self.init(base: WebRouteBox.base) }

        init(base: URL) {
            self.base = base
            let configuration = WebSource.configuration(.foreground)
            configuration.httpAdditionalHeaders?["Accept-Encoding"] = "gzip"
            session = URLSession(configuration: configuration)
        }

        public func list() async throws(RouteBoxProblem) -> Data {
            try await ask(request("photos"), atMost: PhotoList.largest)
        }

        public func picture(of photo: ListedPhoto) async throws(RouteBoxProblem) -> Data {
            var request = request("photos/picture/\(photo.id)")
            // The app looks before each one, and the Wi-Fi can be gone a moment later.
            request.allowsExpensiveNetworkAccess = false
            request.allowsConstrainedNetworkAccess = false
            return try await ask(request, atMost: photo.bytes)
        }

        public func report(_ id: ListedPhoto.ID, for reason: String) async throws(RouteBoxProblem) {
            var request = request("photos/report")
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: any Sendable] = ["format": 1, "id": id, "reason": reason]
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            _ = try await ask(request, atMost: WebRouteBox.longest)
        }

        private func request(_ path: String) -> URLRequest {
            var request = URLRequest(url: base.appending(path: path))
            request.httpShouldHandleCookies = false
            return request
        }

        private func ask(_ request: URLRequest, atMost limit: Int) async throws(RouteBoxProblem) -> Data {
            let (data, status): (Data, Int)
            do { (data, status) = try await WebAnswer(atMost: limit).of(session.dataTask(with: request)) } catch {
                throw WebRouteBox.neverLeft.contains((error as? URLError)?.code ?? .unknown) ? .noConnection : .notNow
            }
            switch status {
            case 200, 204: return data
            case 400, 404, 410, 413: throw .refused
            default: throw .notNow
            }
        }
    }
#endif
