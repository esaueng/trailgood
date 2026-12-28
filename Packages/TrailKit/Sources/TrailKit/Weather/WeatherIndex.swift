import Foundation

/// What an edition of the weather consists of. Only made from a signed index, with the same keys as the trails.
struct WeatherIndex: Sendable {
    static let format = 1
    static let name = "weather-1.json"
    /// Inside of what is signed, so that no other text with a good signature can pass for the weather.
    static let kind = "weather"

    struct Part: Sendable, Hashable, Decodable {
        var file: AppFile
        /// When its model ran, or when the alerts were read.
        var made: Date

        private enum CodingKeys: String, CodingKey { case file, made }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            file = try values.decode(AppFile.self, forKey: .file)
            made = try Date(timeIntervalSince1970: Double(values.decode(Int.self, forKey: .made)))
        }
    }

    /// Only grows.
    let edition: Int
    let published: Date
    /// What could not be made isn't there.
    let parts: [Weather.Part: Part]
    /// As it came, to keep and to check again.
    let signed: Data

    private struct Head: Decodable { var format: Int, kind: String }
    private struct Payload: Decodable {
        var edition: Int
        var published: String
        var forecast, rain, alerts: Part?
    }

    init(signed: Data, keys: [SigningKey]) throws(LibraryProblem) {
        let payload = try AppIndex.payload(of: signed, keys: keys)
        guard let head = try? JSONDecoder().decode(Head.self, from: payload), head.kind == Self.kind else {
            throw .damaged(Self.name)
        }
        guard head.format == Self.format else { throw .newerFormat }
        guard let index = try? JSONDecoder().decode(Payload.self, from: payload), index.edition > 0,
            let published = Date(timestamp: index.published)
        else { throw .damaged(Self.name) }
        (edition, self.published, self.signed) = (index.edition, published, signed)
        parts = [.forecast: index.forecast, .rain: index.rain, .alerts: index.alerts].compactMapValues(\.self)
        guard parts.values.allSatisfy({ $0.file.isSafe && $0.file.bytes <= Self.largestFile }) else {
            throw .damaged(Self.name)
        }
    }

    /// Far more than any part needs, which is under 1 MB.
    static let largestFile = 16 << 20
}
