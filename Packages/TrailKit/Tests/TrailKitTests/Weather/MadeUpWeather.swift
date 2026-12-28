import CryptoKit
import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Weather that is the same everywhere in a small area, signed with the key made for this run.
struct MadeUpWeather {
    static let place = Coordinate(latitude: 45, longitude: -83.5)
    /// 8 in the morning in Detroit.
    static let run = Date(timestamp: "2026-10-05T12:00:00Z")!
    static func hour(_ hours: Double) -> Date { run.addingTimeInterval(hours * 3600) }
    /// So many hours of a hike.
    static func time(_ from: Double, _ to: Double) -> DateInterval { DateInterval(start: hour(from), end: hour(to)) }

    var edition = 1
    var published = MadeUpWeather.hour(1)
    var format = 1
    var kind = "weather"
    /// By hours after the run, in the units of the file: °C, m/s and %. Of spans, the hour they begin at.
    var temperature: (Int) -> Double = { _ in 10 }
    var feels: (Int) -> Double = { _ in 8 }
    var wind: (Int) -> Double = { _ in 3 }
    var gust: (Int) -> Double = { _ in 5 }
    var clouds: (Int) -> Double = { _ in 0 }
    var chance: (Int) -> Double = { _ in 0 }
    var water: (Int) -> Double = { _ in 0 }
    var snow: (Int) -> Double = { _ in 0 }
    var falls: (Int) -> String = { _ in "none" }
    var thunder: (Int) -> Double = { _ in 0 }
    var high: (Int) -> Double = { _ in 10 }
    var isFoggy: (Int) -> Bool = { _ in false }
    var alerts: [[String: Any]] = []
    var zones: [String: [String]] = [:]
    /// Without these.
    var missing: Set<Weather.Part> = []
    var change: (inout [String: Any]) -> Void = { _ in }
    /// This field has one time less than it should, and is otherwise whole.
    var short: String?
    /// Changes what the head says about the fields.
    var changeFields: (inout [[String: Any]]) -> Void = { _ in }
    /// Changes the rest of the head of the forecast.
    var changeHead: (inout [String: Any]) -> Void = { _ in }

    static let kinds = ["none", "rain", "snow", "mix", "ice"]
    /// Every hour, and then every third.
    static let hours = Array(1...36) + stride(from: 39, through: 72, by: 3)
    /// Every hour, and then every 6.
    static let spans = (1..<36).map { ($0, $0 + 1) } + stride(from: 36, to: 72, by: 6).map { ($0, $0 + 6) }

    private static func grid(_ head: [String: Any], _ parts: Data) throws -> Data {
        let head = try Gzip.compress(JSONSerialization.data(withJSONObject: head, options: .sortedKeys))
        return Data("TGWX".utf8) + withUnsafeBytes(of: UInt32(head.count).littleEndian) { Data($0) } + head + parts
    }

    func forecast() throws -> Data {
        let (nx, ny) = (3, 3)
        var content = Data(repeating: 1, count: nx * ny)
        var fields: [[String: Any]] = []
        func add(_ name: String, _ times: [(Int, Int)], step: Double, zero: Double = 0, _ value: (Int) -> Double) {
            fields.append([
                "name": name, "step": step, "zero": zero, "delta": [String](), "from": times.map(\.0),
                "to": times.map(\.1),
            ])
            for time in times {
                content += Data(repeating: UInt8(min((value(time.0) - zero) / step, 250).rounded()), count: nx * ny)
            }
        }
        func add(_ name: String, _ times: [(Int, Int)], names: [String], _ value: (Int) -> String) {
            fields.append([
                "name": name, "names": names, "delta": [String](), "from": times.map(\.0), "to": times.map(\.1),
            ])
            for time in times {
                content += Data(repeating: UInt8(names.firstIndex(of: value(time.0))!), count: nx * ny)
            }
        }
        func moments(_ name: String) -> [(Int, Int)] { Self.hours.map { ($0, $0) }.dropLast(short == name ? 1 : 0) }
        func spans(_ name: String) -> [(Int, Int)] { Self.spans.dropLast(short == name ? 1 : 0) }
        add("temperature", moments("temperature"), step: 0.5, zero: -60, temperature)
        add("feels", moments("feels"), step: 0.5, zero: -60, feels)
        // The daytimes: from 8 in the morning to 8 in the evening.
        add("high", [(0, 12), (24, 36), (48, 60)], step: 0.5, zero: -60, high)
        add("wind", moments("wind"), step: 0.5, wind)
        add("gust", moments("gust"), step: 0.5, gust)
        add("clouds", moments("clouds"), step: 10, clouds)
        add("chance", spans("chance"), step: 5, chance)
        add("water", spans("water"), step: 0.5, water)
        add("snow", spans("snow"), step: 0.5, snow)
        add("kind", spans("kind"), names: Self.kinds, falls)
        add("thunder", spans("thunder"), step: 5, thunder)
        add("fog", moments("fog").prefix(36).map(\.self), names: ["no", "yes"]) { isFoggy($0) ? "yes" : "no" }
        changeFields(&fields)
        let part = try Gzip.compress(content)
        var head: [String: Any] = [
            "format": 1, "kind": "forecast", "run": Int(Self.run.timeIntervalSince1970), "west": -84, "south": 44.5,
            "d_lon": 0.5, "d_lat": 0.5, "nx": nx, "ny": ny, "tile": 16, "fields": fields, "tiles": [[0, part.count]],
        ]
        changeHead(&head)
        return try Self.grid(head, part)
    }

    /// A radar picture from an hour and 5 minutes after the run, and one for each hour from 1 to 4.
    func rain() throws -> Data {
        var parts = Data()
        var frames: [[String: Any]] = []
        for (kind, hours, step) in [
            ("radar", 65.0 / 60, 3), ("forecast", 1, 1), ("forecast", 2, 2), ("forecast", 3, 9),
        ] {
            let part = try Gzip.compress(Data([0, UInt8(step), 0, 255, 0, 0]))
            frames.append([
                "kind": kind, "at": Int(Self.hour(hours).timeIntervalSince1970), "width": 3, "height": 2,
                "part": [parts.count, part.count],
            ])
            parts += part
        }
        return try Self.grid(
            [
                "format": 1, "kind": "rain", "run": Int(Self.run.timeIntervalSince1970), "west": -92.5, "south": 40.9,
                "east": -81.5, "north": 49.1, "frames": frames,
            ], parts)
    }

    static func alert(
        _ id: String, _ event: String = "Wind Advisory", _ severity: String = "Moderate", from: Double, to: Double?,
        expires: Double = 6, outline: [String]? = nil, zones: [String] = [], placed: Bool = true
    ) -> [String: Any] {
        func seconds(_ hours: Double) -> Int { Int(hour(hours).timeIntervalSince1970) }
        return [
            "id": id, "event": event, "severity": severity, "certainty": "Likely", "urgency": "Expected",
            "sent": seconds(0), "from": seconds(from), "to": to.map(seconds) ?? NSNull(), "expires": seconds(expires),
            "headline": NSNull(), "short": NSNull(), "text": "* WHAT...Wind.", "advice": NSNull(), "area": "Alpena",
            "source": "NWS Gaylord MI", "outline": outline ?? NSNull(), "zones": zones, "placed": placed,
        ]
    }

    /// As the server has it.
    func made() throws -> MadeUpEdition {
        var made = MadeUpEdition()
        var payload: [String: Any] = [
            "format": format, "kind": kind, "edition": edition, "published": published.formatted(.iso8601),
        ]
        let list: [String: Any] = [
            "format": 1, "read": Int(Self.hour(1).timeIntervalSince1970), "alerts": alerts, "zones": zones,
        ]
        for (part, kind, data) in [
            (Weather.Part.forecast, "grid", try forecast()), (.rain, "grid", try rain()),
            (.alerts, "json.gz", try Gzip.compress(JSONSerialization.data(withJSONObject: list, options: .sortedKeys))),
        ] {
            guard !missing.contains(part) else {
                payload[part.rawValue] = NSNull()
                continue
            }
            let hash = SHA256.hash(data: data).hex
            let name = "\(part)-\(hash.prefix(16)).\(kind)"
            made.files[name] = data
            payload[part.rawValue] = [
                "file": ["name": name, "bytes": data.count, "sha256": hash],
                "made": Int(Self.run.timeIntervalSince1970),
            ]
        }
        change(&payload)
        made.index = try MadeUpEdition.signed(JSONSerialization.data(withJSONObject: payload, options: .sortedKeys))
        return made
    }

    /// As a phone has it that got it a moment ago.
    static func weather(_ change: (inout MadeUpWeather) -> Void = { _ in }) async throws -> Weather {
        var weather = MadeUpWeather()
        change(&weather)
        let phone = try WeatherPhone(weather)
        guard case .new(let new) = try await phone.library().update() else { throw LibraryProblem.nothing }
        return new
    }
}

/// A phone without weather, and what the server has.
struct WeatherPhone {
    let root: URL
    let server: MadeUpServer

    init(_ weather: MadeUpWeather) throws {
        root = try temporaryFolder().appending(path: "Weather")
        server = MadeUpServer(try weather.made(), parts: root.appending(path: "parts"))
    }

    var store: LibraryStore { LibraryStore(root: root, bundle: nil, keys: [MadeUpEdition.key]) }

    /// The app is opened anew, so many hours after the run.
    func library(
        at hours: Double = 1.5, disk: Disk = Disk(), parts: Set<Weather.Part> = Set(Weather.Part.allCases)
    ) -> WeatherLibrary {
        var store = store
        store.disk = disk
        return WeatherLibrary(store: store, source: server, parts: parts) { MadeUpWeather.hour(hours) }
    }

    func serve(_ change: (inout MadeUpWeather) -> Void) throws {
        var weather = MadeUpWeather()
        change(&weather)
        let made = try weather.made()
        server.set { $0.edition = made }
    }

    /// One bit of a file on the phone is another one, so it is as long as before.
    func change(_ file: AppFile) throws {
        let url = try #require(store.url(of: file))
        var data = try Data(contentsOf: url)
        data[data.count - 1] ^= 1
        try data.write(to: url)
    }

    func files(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path)) ?? []).sorted()
    }
}
