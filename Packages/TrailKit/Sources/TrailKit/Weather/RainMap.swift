import Foundation
import WaterKit

/// Pictures for a map of rain and snow: what the radar saw last, and what is expected for each of the next hours.
///
/// They lie on a map in Web Mercator as they are, with their corners at `area`.
public struct RainMap: Sendable {
    public struct Area: Sendable, Hashable {
        public let west, south, east, north: Double
    }

    /// What a byte of a picture means.
    public enum Step: UInt8, Sendable, CaseIterable {
        case none = 0
        case lightRain, moderateRain, heavyRain
        /// Rain with snow, freezing rain or sleet.
        case lightMix, moderateMix, heavyMix
        case lightSnow, moderateSnow, heavySnow
        /// Nobody knows: no radar reaches there, or the source has no value.
        case unseen = 255
    }

    public struct Frame: Sendable, Hashable, Identifiable {
        public enum Source: String, Sendable {
            /// Seen at `time`. It says nothing about now: write its time next to it.
            case radar
            case forecast
        }

        public let source: Source
        public let time: Date
        public let width, height: Int
        fileprivate let place: [Int]

        public var id: Date { time }

        /// Of a picture from the radar: whether it can still pass for now. Rain can cross a county in half an hour.
        public func age(at now: Date) -> WeatherAge { WeatherAge(made: time, limit: 20 * 60, now: now) }
    }

    /// When the model ran.
    public let made: Date
    public let area: Area
    /// The one from the radar first, when there is one, and then the hours in their order.
    public let frames: [Frame]
    private let file: GridFile

    /// Older than this a radar picture is left out, s: rain has moved on by then.
    public static let radarLimit = 90 * 60.0
    /// The model runs every hour. Older than this it needs a warning, s.
    public static let limit = 6 * 3600.0

    private struct Head: Decodable {
        struct Frame: Decodable {
            var kind: String
            var at, width, height: Int
            var part: [Int]
        }
        var format: Int
        var kind: String
        var run: Int
        var west, south, east, north: Double
        var frames: [Frame]
    }

    init(_ url: URL) throws(LibraryProblem) {
        file = try GridFile(url)
        let head = try file.head(Head.self)
        guard head.format == 1 else { throw .newerFormat }
        guard head.kind == "rain", head.west < head.east, head.south < head.north, head.north < 85,
            head.frames.allSatisfy({ (1...4096).contains($0.width) && (1...4096).contains($0.height) })
        else { throw .damaged(url.lastPathComponent) }
        made = Date(timeIntervalSince1970: Double(head.run))
        area = Area(west: head.west, south: head.south, east: head.east, north: head.north)
        frames = head.frames.compactMap { frame in
            Frame.Source(rawValue: frame.kind).map {
                Frame(
                    source: $0, time: Date(timeIntervalSince1970: Double(frame.at)), width: frame.width,
                    height: frame.height, place: frame.part)
            }
        }
    }

    /// What can still be shown: the full hours to come, the last one while it is the nearest, and the radar unless that is
    /// too old.
    public func frames(at now: Date) -> [Frame] {
        frames.filter {
            switch $0.source {
            case .radar: !WeatherAge(made: $0.time, limit: Self.radarLimit, now: now).isOld
            case .forecast: $0.time > now.addingTimeInterval(-1800)
            }
        }
    }

    /// A byte for each point, row by row from the northwest, each a `Step`. Unpacked every time, so keep only what is shown.
    public func pixels(of frame: Frame) throws(LibraryProblem) -> Data {
        let pixels = try file.part(frame.place)
        guard pixels.count == frame.width * frame.height else { throw .damaged("rain") }
        return pixels
    }

    /// What a picture has for a place: `unseen` outside of it, or where a byte means nothing to this app.
    ///
    /// - Parameter pixels: Those of the same frame.
    public func step(at place: Coordinate, in frame: Frame, pixels: Data) -> Step {
        func height(_ latitude: Double) -> Double { log(tan((45 + latitude / 2) * .pi / 180)) }
        let x = (place.longitude - area.west) / (area.east - area.west)
        let y = (height(area.north) - height(place.latitude)) / (height(area.north) - height(area.south))
        guard (0..<1).contains(x), (0..<1).contains(y), pixels.count == frame.width * frame.height else {
            return .unseen
        }
        let index = Int(y * Double(frame.height)) * frame.width + Int(x * Double(frame.width))
        return Step(rawValue: pixels[pixels.startIndex + index]) ?? .unseen
    }

    public func age(at now: Date) -> WeatherAge { WeatherAge(made: made, limit: Self.limit, now: now) }

    func check() throws {
        for frame in frames {
            try Task.checkCancellation()
            _ = try pixels(of: frame)
        }
    }
}
