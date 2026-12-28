import CryptoKit
import Foundation

/// Weather that a test chooses, the same everywhere in Michigan, in the files that the app gets from the data project. It
/// begins an hour before the test, and goes on for three days.
///
/// The files are as `trailgood-data` says in its README. `MadeUpWeather` in the tests of TrailKit makes the same.
struct TestWeather {
    /// By full hours from the one that the test is in. °C.
    var temperature: (Int) -> Double = { _ in 5 }
    /// How much of the sky is covered, 0 to 100.
    var clouds: (Int) -> Double = { _ in 0 }
    /// Of rain or snow, 0 to 100.
    var chance: (Int) -> Double = { _ in 0 }
    /// "rain", "snow", "mix" or "ice". Needs a chance.
    var falls: (Int) -> String = { _ in "rain" }
    /// 0 to 100.
    var thunder: (Int) -> Double = { _ in 0 }
    /// How many hours older than an hour the forecast and the alerts are. What is said about an hour stays.
    var hoursOld = 0
    /// The event, the text, the first hour and the last. For all of Michigan.
    var alerts: [(event: String, text: String, from: Int, to: Int)] = []
    /// How far south they hold, a latitude.
    var alertsSouth = 41.0
    /// What the pictures of the rain have west and east of the middle of Michigan, in the steps of the file: 0 is dry, 1 to 3
    /// rain, 4 to 6 rain or snow, 7 to 9 snow and 255 not known. The radar is hour 0.
    var rain: (_ hour: Int, _ isWest: Bool) -> UInt8 = { _, _ in 0 }
    /// The same for each place, by the hour, the latitude and the longitude, when west and east aren't enough.
    var rainAt: ((_ hour: Int, _ latitude: Double, _ longitude: Double) -> UInt8)?
    /// Whether there is a forecast at a latitude and longitude, asked for each full degree. There is none far out on the lakes.
    var hasForecast: (_ latitude: Double, _ longitude: Double) -> Bool = { _, _ in true }
    var edition = 1

    /// The hour that the test is in.
    let hour: Date

    init(now: Date = .now) {
        hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }

    /// The one between the west and the east, degrees.
    static let middle = -86.0

    /// Writes all of it into a folder, as the server has it.
    func write(to folder: URL, key: Curve25519.Signing.PrivateKey) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let run = Int(hour.timeIntervalSince1970) - (hoursOld + 1) * 3600
        var payload: [String: Any] = [
            "format": 1, "kind": "weather", "edition": edition,
            "published": Date(timeIntervalSince1970: Double(run + 1800)).formatted(.iso8601),
        ]
        let alerts = try Self.zipped(Self.json(alertList(read: run + 1800)))
        for (part, ending, data) in [
            ("forecast", "grid", try forecast(run)), ("rain", "grid", try rainMap(run)), ("alerts", "json.gz", alerts),
        ] {
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let name = "\(part)-\(hash.prefix(16)).\(ending)"
            try data.write(to: folder.appending(path: name))
            payload[part] = ["file": ["name": name, "bytes": data.count, "sha256": hash], "made": run]
        }
        let text = try Self.json(payload)
        let signed: [String: Any] = [
            "payload": text.base64EncodedString(),
            "signatures": [["key": "test", "ed25519": try key.signature(for: text).base64EncodedString()]],
        ]
        try Self.json(signed).write(to: folder.appending(path: "weather-1.json"))
    }

    private func forecast(_ run: Int) throws -> Data {
        // Hours after the run, which the tests don't count from.
        let first = hoursOld + 1
        let hours = Array(1...(36 + hoursOld))
        let moments = hours + (1...12).map { hours.last! + $0 * 3 }
        let last = hours.last!
        let spans =
            hours.dropLast().map { ($0, $0 + 1) } + stride(from: last, to: last + 36, by: 6).map { ($0, $0 + 6) }
        // One point for each degree, all in one tile.
        let (nx, ny) = (12, 10)
        let points = (0..<ny).flatMap { y in (0..<nx).map { x in hasForecast(40 + Double(y), -92 + Double(x)) } }
        let count = points.count(where: \.self)
        var content = Data(points.map { $0 ? 1 : 0 })
        var fields: [[String: Any]] = []
        func add(
            _ name: String, _ times: [(Int, Int)], step: Double, zero: Double = 0, _ value: (Int) -> Double
        ) {
            fields.append([
                "name": name, "step": step, "zero": zero, "delta": [String](), "from": times.map(\.0),
                "to": times.map(\.1),
            ])
            for time in times {
                let number = UInt8(min(max((value(time.0 - first) - zero) / step, 0), 250).rounded())
                content += Data(repeating: number, count: count)
            }
        }
        let at = moments.map { ($0, $0) }
        for name in ["temperature", "feels"] { add(name, at, step: 0.5, zero: -60, temperature) }
        add("wind", at, step: 0.5) { _ in 2 }
        add("gust", at, step: 0.5) { _ in 4 }
        add("clouds", at, step: 10, clouds)
        add("chance", spans, step: 5, chance)
        for name in ["water", "snow"] { add(name, spans, step: 0.5) { chance($0) > 0 ? 1 : 0 } }
        let kinds = ["none", "rain", "snow", "mix", "ice"]
        fields.append([
            "name": "kind", "names": kinds, "delta": [String](), "from": spans.map(\.0), "to": spans.map(\.1),
        ])
        for span in spans {
            let hour = span.0 - first
            let kind = chance(hour) > 0 ? kinds.firstIndex(of: falls(hour)) ?? 0 : 0
            content += Data(repeating: UInt8(kind), count: count)
        }
        add("thunder", spans, step: 5, thunder)
        let part = try Self.zipped(content)
        return try Self.grid(
            [
                "format": 1, "kind": "forecast", "run": run, "west": -92, "south": 40, "d_lon": 1, "d_lat": 1, "nx": nx,
                "ny": ny, "tile": 16, "fields": fields, "tiles": [[0, part.count]],
            ], part)
    }

    /// A radar picture from the start of this hour, and the 12 hours after it.
    private func rainMap(_ run: Int) throws -> Data {
        let (west, east, width, height) = (-92.0, -81.0, 88, 96)
        var parts = Data()
        var frames: [[String: Any]] = []
        for number in 0...12 {
            let pixels = (0..<height).flatMap { row in
                (0..<width).map { column in
                    let longitude = west + (Double(column) + 0.5) / Double(width) * (east - west)
                    // As good as in Web Mercator for so few of them.
                    let latitude = 49 - (Double(row) + 0.5) / Double(height) * 8
                    return rainAt?(number, latitude, longitude) ?? rain(number, longitude < Self.middle)
                }
            }
            let part = try Self.zipped(Data(pixels))
            frames.append([
                "kind": number == 0 ? "radar" : "forecast", "at": Int(hour.timeIntervalSince1970) + number * 3600,
                "width": width, "height": height, "part": [parts.count, part.count],
            ])
            parts += part
        }
        return try Self.grid(
            [
                "format": 1, "kind": "rain", "run": run, "west": west, "south": 41, "east": east, "north": 49,
                "frames": frames,
            ], parts)
    }

    private func alertList(read: Int) -> [String: Any] {
        func seconds(_ hours: Int) -> Int { Int(hour.timeIntervalSince1970) + hours * 3600 }
        return [
            "format": 1, "read": read,
            "zones": ["all": [Self.outline([(alertsSouth, -92), (49, -92), (49, -81), (alertsSouth, -81)])]],
            "alerts": alerts.enumerated().map { number, alert -> [String: Any] in
                [
                    "id": "test-\(number)", "event": alert.event, "severity": "Severe", "certainty": "Likely",
                    "urgency": "Expected", "sent": read, "from": seconds(alert.from), "to": seconds(alert.to),
                    "expires": seconds(alert.to), "headline": NSNull(), "short": NSNull(), "text": alert.text,
                    "advice": NSNull(), "area": "Michigan", "source": "NWS Gaylord MI", "outline": NSNull(),
                    "zones": ["all"], "placed": true,
                ]
            },
        ]
    }

    // MARK: How the files are written

    private static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
    }

    private static func grid(_ head: [String: Any], _ parts: Data) throws -> Data {
        let head = try zipped(json(head))
        return Data("TGWX".utf8) + bytes(UInt32(head.count)) + head + parts
    }

    private static func bytes(_ number: UInt32) -> Data { withUnsafeBytes(of: number.littleEndian) { Data($0) } }

    private static let checks = (0..<256).map { number in
        (0..<8).reduce(UInt32(number)) { sum, _ in sum >> 1 ^ (sum & 1 == 1 ? 0xEDB8_8320 : 0) }
    }

    /// What Foundation calls zlib is the inside of a gzip file.
    private static func zipped(_ data: Data) throws -> Data {
        var sum: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { for byte in $0 { sum = sum >> 8 ^ checks[Int((sum ^ UInt32(byte)) & 0xFF)] } }
        let head = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3])
        return try head + ((data as NSData).compressed(using: .zlib) as Data) + bytes(~sum) + bytes(UInt32(data.count))
    }

    /// Google's Encoded Polyline, latitude first.
    private static func outline(_ places: [(Double, Double)]) -> String {
        var text = ""
        var last = (0, 0)
        func add(_ step: Int) {
            var rest = step < 0 ? ~(step << 1) : step << 1
            while rest >= 0x20 {
                text.append(Character(UnicodeScalar(UInt8(rest & 0x1F | 0x20) + 63)))
                rest >>= 5
            }
            text.append(Character(UnicodeScalar(UInt8(rest) + 63)))
        }
        for (latitude, longitude) in places {
            let next = (Int((latitude * 1e5).rounded()), Int((longitude * 1e5).rounded()))
            add(next.0 - last.0)
            add(next.1 - last.1)
            last = next
        }
        return text
    }
}

extension TestWeather {
    /// A front from the west, with rain in the south, snow in the north and both between them, and an alert for it.
    static var front: TestWeather {
        var weather = TestWeather()
        weather.temperature = { 4 - Double($0) / 3 }
        weather.clouds = { $0 < 2 ? 40 : 90 }
        weather.chance = { $0 < 2 ? 5 : min(Double($0) * 20, 90) }
        weather.alerts = [
            (
                "Winter Weather Advisory",
                """
                * WHAT...Mixed precipitation expected. Total snow accumulations up to 3 inches and ice accumulations \
                around a light glaze.

                * WHERE...Portions of northern Michigan.

                * WHEN...Until midnight tonight.

                * IMPACTS...Plan on slippery road conditions. Trails and boardwalks can be icy.
                """, 0, 9
            )
        ]
        weather.rainAt = { hour, latitude, longitude in
            // How far behind the front it is, degrees.
            let behind = -90.5 + Double(hour) * 0.8 + sin(latitude * 3) * 0.5 - longitude
            guard 0..<4 ~= behind else { return longitude < -91.3 ? 255 : 0 }
            let strength = behind < 0.8 || behind > 3 ? 0 : behind < 1.5 || behind > 2.3 ? 1 : 2
            return UInt8((latitude > 46 ? 7 : latitude > 44.9 ? 4 : 1) + strength)
        }
        return weather
    }
}
