import CryptoKit
import XCTest

/// Owns a test's scratch directory for as long as the test needs its files.
final class TestFolder: Sendable {
    let url: URL

    init(in parent: URL = .temporaryDirectory, prefix: String = "") {
        url = parent.appending(path: "\(prefix)\(UUID())", directoryHint: .isDirectory)
    }

    deinit { remove() }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

/// The published trails, with closures that a test chooses, signed with a key of its own. The app reads them from this
/// computer, so no test needs a connection, and none changes when a trail closes. `scripts/get-pack.sh --maps` gets them.
@MainActor
struct TestEdition {
    /// The two regions whose maps are there.
    static let northeast = "northeast-michigan"
    static let straits = "straits"

    /// What can be downloaded. A file named `offline` or `cellular` in it says what connection there is.
    let folder: URL
    /// What the app brings along. The same, unless a test makes it older.
    let inApp: URL
    private let root: URL
    private let directory: TestFolder
    private let key = Curve25519.Signing.PrivateKey()
    var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }
    /// The maps that are on the iPhone from the start.
    var maps: [String] = [northeast]
    /// Before each piece of a file, ms.
    var pause = 0
    /// Whether those maps came with their height lines.
    var mapsHaveLines = true
    /// A finished hike along these places, instead of those in the simulator. The app makes it the first time.
    var hike: (trail: String, places: [(latitude: Double, longitude: Double)])?
    /// Whether hikes can be sent, into a folder in place of the service.
    var sendsHikes = false
    private var hikesArrive: URL {
        root.deletingLastPathComponent().appending(path: "Arrived", directoryHint: .isDirectory)
    }
    /// Where the app looks for weather. There is none until `set(_:)` puts some there.
    private var weather: URL {
        root.deletingLastPathComponent().appending(path: "Weather", directoryHint: .isDirectory)
    }

    private static let pack = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Pack", directoryHint: .isDirectory)
    /// Those around Norway Ridge and Cedar Run, cut out of the ones for Northeast Michigan.
    private static let heightLines = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "Fixtures/contours-northeast-michigan.pmtiles")

    /// - Parameters:
    ///   - daysOld: How long ago the closures were read.
    ///   - daysOldInApp: The same for those that come with the app, when they are to be older.
    ///   - replacedMap: The region whose map the app knows by a name that isn't published any more.
    ///   - hilly: Trails of Northeast Michigan that get heights, made up. The published ones can still be without any.
    ///   - doubted: Trails of Northeast Michigan on land that may be private, and why.
    ///   - closedSince: Trails that are closed in what is published, and not yet in the app.
    ///   - closedSomewhereSince: The same for trails with a closed part that nobody can place.
    ///   - lines: Whether there are height lines for Northeast Michigan. No other region has any.
    ///   - watchMaps: The files that are published as the watch's maps of regions from close up. No other region has any.
    init(
        daysOld: Double = 0, daysOldInApp: Double? = nil, replacedMap: String? = nil, hilly: Set<String> = [],
        doubted: [String: String] = [:], lines: Bool = true, closedSince: Set<String> = [],
        closedSomewhereSince: Set<String> = [], watchMaps: [String: URL] = [:], in parent: URL = .temporaryDirectory
    ) throws {
        directory = TestFolder(in: parent, prefix: "Edition-")
        let test = directory.url
        folder = test.appending(path: "Published", directoryHint: .isDirectory)
        root = test.appending(path: "OnPhone", directoryHint: .isDirectory)
        inApp = daysOldInApp == nil ? folder : test.appending(path: "InApp", directoryHint: .isDirectory)
        try write(
            to: folder, daysOld: daysOld, number: 1, withMaps: true, hilly: hilly, doubted: doubted, lines: lines,
            closed: closedSince, somewhere: closedSomewhereSince, watchMaps: watchMaps)
        if let daysOldInApp {
            try write(
                to: inApp, daysOld: daysOldInApp, number: 0, withMaps: false, replacedMap: replacedMap, lines: lines,
                watchMaps: watchMaps)
        }
    }

    /// An app that uses these trails, and has none of an earlier start.
    func app(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        use(in: app)
        return app
    }

    func use(in app: XCUIApplication) {
        app.launchEnvironment = [
            "TRAILS_FROM": folder.path, "TRAILS_IN_APP": inApp.path, "TRAILS_ROOT": root.path,
            "TRAILS_KEY": publicKey, "WEATHER_FROM": weather.path,
            "TRAILS_MAPS": maps.joined(separator: " "), "TRAILS_PAUSE": "\(pause)",
        ]
        if let hike {
            app.launchEnvironment["HIKES_ROOT"] = root.deletingLastPathComponent().appending(path: "Hikes").path
            app.launchEnvironment["HIKED_ON"] = hike.trail
            app.launchEnvironment["HIKED_ALONG"] = hike.places.map { "\($0.latitude),\($0.longitude)" }.joined(
                separator: " ")
        }
        if sendsHikes {
            try? FileManager.default.createDirectory(at: hikesArrive, withIntermediateDirectories: true)
            app.launchEnvironment["HIKES_TO"] = hikesArrive.path
            // Not what another test has chosen.
            let reach = #""quarterMile""#.utf8.map { String(format: "%02x", $0) }.joined()
            app.launchArguments += ["-leftOutAtBothEnds", "<\(reach)>"]
        }
        if !mapsHaveLines { app.launchEnvironment["TRAILS_MAPS_WITHOUT_LINES"] = "1" }
    }

    /// Whether there is a connection, or only cellular, from now on.
    func set(_ connection: String, _ isOn: Bool) throws {
        let mark = folder.appending(path: connection)
        if isOn { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
    }

    /// What the weather is from now on. The app gets it when it comes to the front, but not twice in ten minutes.
    func set(_ weather: TestWeather) throws { try weather.write(to: self.weather, key: key) }

    /// Whether there is a connection for the weather, from now on.
    func setWeather(offline: Bool) throws {
        let mark = weather.appending(path: "offline")
        if offline { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
    }

    /// Whether there is no connection for sending hikes, `offline`, the service takes none now, `full`, or none arrives as long
    /// as this lasts, `slow`.
    func setSending(_ mark: String, _ isOn: Bool) throws {
        try FileManager.default.createDirectory(at: hikesArrive, withIntermediateDirectories: true)
        let mark = hikesArrive.appending(path: mark)
        if isOn { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
    }

    /// Whether the app has come this far with one that is `slow`: `under-way`, or `stopped`.
    func isSending(_ mark: String) -> Bool {
        FileManager.default.fileExists(atPath: hikesArrive.appending(path: mark).path)
    }

    /// The hikes that have arrived.
    func sent() throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: hikesArrive, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }
    }

    /// The next version of `app` comes with the published trails, and those from before are gone.
    func updateWithoutTheOldTrails(_ app: XCUIApplication) throws {
        try FileManager.default.removeItem(at: root)
        app.launchEnvironment["TRAILS_IN_APP"] = folder.path
    }

    func remove() { directory.remove() }

    // MARK: Making it

    private func write(
        to folder: URL, daysOld: Double, number: Int, withMaps: Bool, replacedMap: String? = nil,
        hilly: Set<String> = [], doubted: [String: String] = [:], lines: Bool, closed: Set<String> = [],
        somewhere: Set<String> = [], watchMaps: [String: URL]
    ) throws {
        let files = FileManager.default
        let trails = Self.pack.appending(path: "Trails")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        guard files.fileExists(atPath: trails.path), files.fileExists(atPath: Self.pack.appending(path: "Maps").path)
        else {
            throw NSError(
                domain: "TestEdition", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Run scripts/get-pack.sh --maps first"])
        }
        for from in [trails] + (withMaps ? [Self.pack.appending(path: "Maps")] : []) {
            // On this Mac a copy takes no space.
            for file in try files.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
                try files.copyItem(at: file, to: folder.appending(path: file.lastPathComponent))
            }
        }
        let index = folder.appending(path: "index-1.json")
        let envelope = try Self.object(Data(contentsOf: index))
        let old = try XCTUnwrap((envelope["payload"] as? String).flatMap { Data(base64Encoded: $0) })
        var payload = try Self.object(old)
        let name = try XCTUnwrap((payload["closures"] as? [String: Any])?["name"] as? String)
        let closures = try Self.closures(
            from: Self.unzipped(Data(contentsOf: folder.appending(path: name))), daysOld: daysOld, closed: closed,
            somewhere: somewhere)
        payload["closures"] = try Self.add(closures, named: "closures", to: folder)
        payload["edition"] = try XCTUnwrap(payload["edition"] as? Int) + number
        payload["published"] = Self.time(daysOld: daysOld)
        payload["regions"] = (payload["regions"] as? [[String: Any]])?.map { region in
            guard let replacedMap, region["id"] as? String == replacedMap, var map = region["basemap"] as? [String: Any]
            else { return region }
            (map["name"], map["sha256"]) = ("basemap-replaced.pmtiles", String(repeating: "0", count: 64))
            return region.merging(["basemap": map]) { $1 }
        }
        // The published ones, if there are any, would change what the tests see.
        let contours =
            lines
            ? try Self.add(Data(contentsOf: Self.heightLines), named: "contours", as: "pmtiles", to: folder) : nil
        payload["regions"] = try (payload["regions"] as? [[String: Any]])?.map { region in
            var region = region
            region["contours"] = region["id"] as? String == Self.northeast ? contours : nil
            region["watch"] = try (region["id"] as? String).flatMap { id in
                try watchMaps[id].map {
                    try Self.add(Data(contentsOf: $0), named: "watch-\(id)", as: "pmtiles", to: folder)
                }
            }
            return region
        }
        if !doubted.isEmpty {
            let name = try XCTUnwrap((payload["catalog"] as? [String: Any])?["name"] as? String)
            var all = try Self.object(Self.unzipped(Data(contentsOf: folder.appending(path: name))))
            all["hikes"] = (all["hikes"] as? [[String: Any]])?.map { Self.doubt($0, doubted) }
            payload["catalog"] = try Self.add(
                JSONSerialization.data(withJSONObject: all), named: "catalog", to: folder)
        }
        if !hilly.isEmpty || !doubted.isEmpty {
            payload["regions"] = try (payload["regions"] as? [[String: Any]])?.map { region in
                guard region["id"] as? String == Self.northeast, let trails = region["trails"] as? [String: Any],
                    let name = trails["name"] as? String
                else { return region }
                let data = try Self.trails(
                    from: Self.unzipped(Data(contentsOf: folder.appending(path: name))), hilly: hilly, doubted: doubted)
                return region.merging(["trails": try Self.add(data, named: "trails", to: folder)]) { $1 }
            }
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let signed: [String: Any] = [
            "payload": data.base64EncodedString(),
            "signatures": [["key": "test", "ed25519": try key.signature(for: data).base64EncodedString()]],
        ]
        try JSONSerialization.data(withJSONObject: signed).write(to: index)
    }

    /// The regions in the published trails.
    static func regions() throws -> [String] {
        let envelope = try object(Data(contentsOf: pack.appending(path: "Trails/index-1.json")))
        let payload = try XCTUnwrap((envelope["payload"] as? String).flatMap { Data(base64Encoded: $0) })
        return try XCTUnwrap(object(payload)["regions"] as? [[String: Any]]).compactMap { $0["id"] as? String }
    }

    /// Puts a file with what is new among the published ones, and says what the index has to.
    private static func add(
        _ data: Data, named name: String, as kind: String = "json", to folder: URL
    ) throws -> [String: Any] {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let file = "\(name)-\(hash.prefix(16)).\(kind)"
        try data.write(to: folder.appending(path: file))
        return ["name": file, "bytes": data.count, "sha256": hash]
    }

    /// With heights every 20 m along the lines of these trails, in the short form of the data. They hang on the place alone,
    /// so lines that meet have the same height there.
    private static func trails(from data: Data, hilly: Set<String>, doubted: [String: String]) throws -> Data {
        var all = try object(data)
        all["features"] = (all["features"] as? [[String: Any]])?.map { trail in
            trail.merging(["properties": doubt(trail["properties"] as? [String: Any] ?? [:], doubted)]) { $1 }
        }
        guard !hilly.isEmpty else { return try JSONSerialization.data(withJSONObject: all) }
        var heights: [String: String] = [:]
        for trail in try XCTUnwrap(all["features"] as? [[String: Any]]) {
            guard let id = trail["id"] as? String, hilly.contains(id) else { continue }
            let geometry = try XCTUnwrap(trail["geometry"] as? [String: Any])
            let lines = try XCTUnwrap(geometry["coordinates"] as? [[[Double]]])
            heights[id] = lines.map { short(places(along: $0).map(height)) }.joined(separator: " ")
        }
        XCTAssertEqual(heights.count, hilly.count)
        all["heights"] = heights
        return try JSONSerialization.data(withJSONObject: all)
    }

    private static func doubt(_ trail: [String: Any], _ doubted: [String: String]) -> [String: Any] {
        guard let id = trail["id"] as? String, let why = doubted[id] else { return trail }
        return trail.merging(["may_be_private": why]) { $1 }
    }

    /// Hills of about 60 ft, half a mile from one to the next. In half metres.
    private static func height(at place: [Double]) -> Int {
        Int((380 + 18 * sin(place[1] * 900) + 12 * cos(place[0] * 1100)).rounded())
    }

    private static func places(along line: [[Double]]) -> [[Double]] {
        var offsets = [0.0]
        for (a, b) in zip(line, line.dropFirst()) {
            let east = (b[0] - a[0]) * 111_195 * cos(a[1] * .pi / 180)
            offsets.append(offsets[offsets.count - 1] + hypot((b[1] - a[1]) * 111_195, east))
        }
        let steps = max(1, Int((offsets[offsets.count - 1] / 20).rounded()))
        var part = 0
        return (0...steps).map { step in
            let offset = offsets[offsets.count - 1] * Double(step) / Double(steps)
            while part < line.count - 2, offsets[part + 1] < offset { part += 1 }
            let share = (offset - offsets[part]) / max(offsets[part + 1] - offsets[part], 0.001)
            return zip(line[part], line[part + 1]).map { $0 + ($1 - $0) * share }
        }
    }

    /// Each as the difference to the one before, five bits a letter.
    private static func short(_ heights: [Int]) -> String {
        var (text, last) = ("", 0)
        for height in heights {
            var value = height < last ? ~((height - last) << 1) : (height - last) << 1
            last = height
            while value >= 0x20 {
                text.unicodeScalars.append(UnicodeScalar(UInt8(value & 0x1F | 0x20) + 63))
                value >>= 5
            }
            text.unicodeScalars.append(UnicodeScalar(UInt8(value) + 63))
        }
        return text
    }

    /// One trail is closed and one partly, whatever the state says today.
    private static func closures(from data: Data, daysOld: Double, closed: Set<String>, somewhere: Set<String>) throws
        -> Data
    {
        var all = try object(data)
        let time = time(daysOld: daysOld)
        all["read"] = (all["read"] as? [String: Any])?.mapValues { _ in time }
        var hikes = try XCTUnwrap(all["hikes"] as? [String: [String: Any]])
        func set(
            _ id: String, _ status: String, miles: Double, reason: String, sections: [[String: Any]],
            isPlaced: Bool = true
        ) {
            hikes[id] = [
                "access": [
                    "status": status, "closed_miles": miles, "sections_placed": isPlaced, "reasons": [reason],
                    "notes": [],
                    "season": NSNull(), "as_of": time, "barred": false,
                ], "sections": sections,
            ]
        }
        set(
            "chippewa-hills-pathway", "closed", miles: 11.59, reason: "Temporarily Closed Due To Timber Harvest",
            sections: [])
        let bridge = "Temporarily Closed Due To Bridge Maintenance Or Repair"
        set(
            "high-country-pathway", "partly_closed", miles: 0.29, reason: bridge,
            sections: [["kind": "closed", "status": bridge, "note": "", "on_route": true, "lines": [closedPart]]])
        for id in ["cedar-run-nature-trail", "norway-ridge-pathway"] {
            hikes[id] = [
                "access": [
                    "status": "no_closure_listed", "closed_miles": 0, "sections_placed": NSNull(), "reasons": [],
                    "notes": [], "season": NSNull(), "as_of": time, "barred": false,
                ], "sections": [],
            ]
        }
        for id in closed { set(id, "closed", miles: 1, reason: "Flooded", sections: []) }
        for id in somewhere {
            set(id, "partly_closed", miles: 1, reason: "Flooded", sections: [], isPlaced: false)
        }
        for (id, var hike) in hikes {
            guard var access = hike["access"] as? [String: Any], access["as_of"] is String else { continue }
            access["as_of"] = time
            hike["access"] = access
            hikes[id] = hike
        }
        all["hikes"] = hikes
        return try JSONSerialization.data(withJSONObject: all)
    }

    /// At the bridge over the Black River.
    private static let closedPart: [[Double]] = [
        [-84.37804, 45.114162], [-84.377393, 45.114272], [-84.37705, 45.114374], [-84.377023, 45.11452],
        [-84.377041, 45.114724], [-84.376967, 45.114894], [-84.376915, 45.11507], [-84.376943, 45.11517],
        [-84.376967, 45.115332], [-84.376982, 45.115507], [-84.376949, 45.115595], [-84.376987, 45.115684],
        [-84.377033, 45.115768], [-84.377046, 45.115865], [-84.377108, 45.115937], [-84.377097, 45.116025],
        [-84.377153, 45.116104], [-84.377123, 45.116187], [-84.377107, 45.116362], [-84.377053, 45.116529],
        [-84.37708, 45.116707], [-84.377112, 45.116789], [-84.377174, 45.116872], [-84.377099, 45.116945],
        [-84.377178, 45.117012], [-84.377285, 45.117047], [-84.377372, 45.117115], [-84.377422, 45.1172],
        [-84.377444, 45.117287], [-84.377537, 45.117328], [-84.377718, 45.117509],
    ]

    private static func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func time(daysOld: Double) -> String {
        Date.now.addingTimeInterval(-daysOld * 86_400).formatted(.iso8601)
    }

    /// Without the ten bytes in front and the eight behind, a gzip file is what Foundation calls zlib.
    private static func unzipped(_ data: Data) throws -> Data {
        try (data.dropFirst(10).dropLast(8) as NSData).decompressed(using: .zlib) as Data
    }
}

extension XCTestCase {
    /// Trails as they are published, with the map of Northeast Michigan on the iPhone, in an app that isn't running yet.
    @MainActor
    func appWithTrails(
        _ arguments: [String] = [], daysOld: Double = 0, hilly: Set<String> = []
    ) throws -> XCUIApplication {
        let edition = try TestEdition(daysOld: daysOld, hilly: hilly)
        addTeardownBlock { @MainActor in edition.remove() }
        return edition.app(arguments)
    }
}
