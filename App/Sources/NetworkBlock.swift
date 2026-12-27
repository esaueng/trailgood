import Foundation
import MapLibre
import OSLog

/// Makes sure the map can never use a connection: every web request it tries fails at once.
/// A mistake in the map style then shows up as a missing tile at home, not on the trail.
final class NetworkBlock: URLProtocol {
    private static let log = Logger(subsystem: "app.trailgood", category: "network")

    static func install() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NetworkBlock.self]
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = configuration
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.log.error("Blocked a map request: \(self.request.url?.absoluteString ?? "no address", privacy: .public)")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
