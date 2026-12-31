import Foundation
import Observation
import Synchronization
import Testing
import TrailKit

/// Every number the app says, in both kinds of units.
struct UnitsTests {
    static let miles = UnitChoice(length: .miles, pace: .minutes, temperature: .fahrenheit)
    static let kilometers = UnitChoice(length: .kilometers, pace: .speed, temperature: .celsius)

    private func plain(_ text: String) -> String { text.replacing("\u{00A0}", with: " ") }

    @Test func distancesAndHeights() {
        Units.$inTest.withValue(Self.miles) {
            #expect(plain(Units.long(2100)) == "1.3 mi" && plain(Units.long(miles: 2.1)) == "2.1 mi")
            #expect(plain(Units.short(73)) == "240 ft" && plain(Units.short(402)) == "0.2 mi")
            #expect(plain(Units.far(27_000)) == "17 mi" && plain(Units.share(left: 3862, of: 5794)) == "1.2 of 3.6 mi")
            #expect(plain(Units.height(feet: 312)) == "310 ft" && plain(Units.height(1800)) == "5,910 ft")
        }
        Units.$inTest.withValue(Self.kilometers) {
            #expect(plain(Units.long(2100)) == "2.1 km" && plain(Units.long(miles: 2.1)) == "3.4 km")
            #expect(plain(Units.short(73)) == "70 m" && plain(Units.short(402)) == "0.4 km")
            #expect(plain(Units.far(27_000)) == "27 km" && plain(Units.share(left: 3862, of: 5794)) == "1.9 of 5.8 km")
            #expect(plain(Units.height(feet: 312)) == "95 m" && plain(Units.height(1800)) == "1,800 m")
        }
    }

    @Test func paces() {
        // 26 minutes a mile.
        let pace = 26 * 60 / Units.mile
        Units.$inTest.withValue(Self.miles) {
            #expect(Units.pace(pace) == "26:00" && Units.paceName == "a mile")
            #expect(Units.pace(pace * 1.007) == "26:15" && Units.pace(pace * 1.007, exactly: true) == "26:11")
            #expect(Units.paceSpoken(pace * 1.007) == "26 minutes 15 seconds a mile")
            #expect(Units.paceSpoken(pace) == "26 minutes a mile" && Units.minutes(pace) == "26 minutes a mile")
            #expect(plain(Units.speed(pace)) == "2.3 mph")
        }
        var units = Self.miles
        units.pace = .speed
        Units.$inTest.withValue(units) {
            #expect(Units.pace(pace) == "2.3" && Units.paceName == "mph")
            #expect(Units.paceSpoken(pace) == "2.3 miles an hour")
        }
        Units.$inTest.withValue(Self.kilometers) {
            #expect(Units.pace(pace) == "3.7" && Units.paceName == "km/h" && plain(Units.speed(pace)) == "3.7 km/h")
            #expect(
                Units.paceSpoken(pace) == "3.7 kilometers an hour" && Units.minutes(pace) == "16 minutes a kilometer")
        }
        units = Self.kilometers
        units.pace = .minutes
        Units.$inTest.withValue(units) { #expect(Units.pace(pace) == "16:15" && Units.paceName == "a km") }
    }

    @Test func heat() {
        Units.$inTest.withValue(Self.miles) {
            #expect(Units.temperature(5) == "41°" && Units.temperature(-20) == "-4°")
        }
        Units.$inTest.withValue(Self.kilometers) {
            #expect(Units.temperature(5) == "5°" && Units.temperature(-0.3) == "0°")
        }
    }

    @Test func times() {
        #expect(plain(Units.span(62 * 60)) == "1 h 2 min" && plain(Units.span(1190)) == "20 min")
        #expect(plain(Units.span(7200)) == "2 h" && plain(Units.span(0)) == "0 min")
        #expect(plain(Units.duration(from: 35 * 60, to: 45 * 60)) == "35 to 45 min")
        #expect(plain(Units.duration(from: 34 * 60, to: 41 * 60)) == "30 to 45 min")
        #expect(plain(Units.duration(from: 45 * 60, to: 70 * 60)) == "45 min to 1¼ hours")
        #expect(plain(Units.duration(from: 53 * 60, to: 5400)) == "50 min to 1½ hours")
        #expect(plain(Units.duration(from: 3600, to: 5400)) == "1 to 1½ hours")
        #expect(plain(Units.duration(from: 5400, to: 7200)) == "1½ to 2 hours")
        #expect(plain(Units.duration(from: 100, to: 300)) == "5 min")
        #expect(plain(Units.duration(hours: 2.4)) == "2½ hours" && plain(Units.duration(hours: 0.87)) == "50 min")
    }

    @Test func readOut() {
        let texts = [
            "1.3\u{00A0}mi": "1.3 miles", "1\u{00A0}mi": "1 mile", "240\u{00A0}ft": "240 feet",
            "2½\u{00A0}h": "2½ hours", "½\u{00A0}mile": "½\u{00A0}mile", "1\u{00A0}h 2\u{00A0}min": "1 hour 2 minutes",
            "2.5\u{00A0}mph": "2.5 miles an hour", "3.9\u{00A0}km/h": "3.9 kilometers an hour",
            "1,200\u{00A0}m": "1,200 meters", "-4°, snow": "minus 4 degrees, snow", "41°": "41 degrees",
            "46\u{00A0}MB": "46 megabytes",
            "The trail is 200\u{00A0}ft to your left. I am 5 m off": "The trail is 200 feet to your left. I am 5 m off",
        ]
        for (text, spoken) in texts { #expect(Units.spoken(text) == spoken) }
    }

    private func text(_ metresPerPoint: Double, _ pace: PersonalPace) -> String? {
        MapScale(metresPerPoint: metresPerPoint, pace: pace).map { plain($0.text) }
    }

    @Test func theScaleOfTheMap() throws {
        try Units.$inTest.withValue(Self.miles) {
            #expect(
                Units.scales.map { plain($0.name) } == [
                    "100 ft", "200 ft", "500 ft", "¼ mile", "½ mile", "1 mile", "2 miles", "5 miles", "10 miles",
                    "25 miles", "50 miles",
                ])
            let pace = PersonalPace.rule.set(byHand: 3600 / (2.4 * Units.mile))
            let quarter = try #require(MapScale(metresPerPoint: 4, pace: pace))
            #expect(plain(quarter.text) == "¼ mile, about 5 min" && abs(quarter.width - 100.6) < 0.1)
            #expect(quarter.spoken == "¼ mile, about 5 minutes".replacing("¼ ", with: "¼\u{00A0}"))
            #expect(text(30, pace) == "2 miles, about 50 min")
            #expect(text(1.5, pace) == "500 ft")
            #expect(text(5000, pace) == "50 miles")
            // Closer than the shortest has room for, and before the map has a size.
            #expect(MapScale(metresPerPoint: 0.1, pace: pace) == nil && MapScale(metresPerPoint: 0, pace: pace) == nil)
            #expect(MapScale(metresPerPoint: .nan, pace: pace) == nil)
        }
        Units.$inTest.withValue(Self.kilometers) {
            #expect(
                Units.scales.map { plain($0.name) } == [
                    "50 m", "100 m", "200 m", "500 m", "1 km", "2 km", "5 km", "10 km", "20 km", "50 km", "100 km",
                ])
            #expect(text(5, .rule) == "500 m, about 10 min")
            #expect(text(45, .rule) == "5 km")
        }
    }

    // MARK: Chosen and kept

    private func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: UUID().uuidString)) }

    @Test func whatIsChosenIsKept() throws {
        let defaults = try defaults()
        let units = Setting<UnitChoice>("units", in: defaults) { Self.miles }
        #expect(units.value == Self.miles && defaults.data(forKey: "units") == nil)
        units.value.temperature = .celsius
        let again = Setting<UnitChoice>("units", in: defaults) { Self.kilometers }
        #expect(again.value.length == .miles && again.value.temperature == .celsius)
        // One that can't be read is as if nothing was chosen.
        defaults.set(Data("{".utf8), forKey: "units")
        #expect(Setting<UnitChoice>("units", in: defaults) { Self.kilometers }.value == Self.kilometers)
    }

    /// A screen that shows a text with a number in it, and nothing about units, changes with them.
    @Test func everyTextChangesAtOnce() throws {
        let units = Setting<UnitChoice>("units", in: try defaults()) { Self.miles }
        let heard = Heard()
        withObservationTracking {
            _ = units.value.length
        } onChange: {
            heard.all.withLock { $0.append(Self.kilometers) }
        }
        #expect(heard.all.withLock { $0 } == [])
        units.value = Self.kilometers
        #expect(heard.all.withLock { $0 } == [Self.kilometers])
        units.onChange { new in heard.all.withLock { $0.append(new) } }
        units.value = Self.miles
        #expect(heard.all.withLock { $0 } == [Self.kilometers, Self.miles])
    }

    /// Every number asks for them, and the system takes long to say it.
    @Test func theDeviceIsAskedOnce() {
        let units = UnitChoice.ofThisDevice
        let asked = UnitChoice.timesAsked.load(ordering: .relaxed)
        for _ in 0..<100 { #expect(UnitChoice.ofThisDevice == units) }
        #expect(UnitChoice.timesAsked.load(ordering: .relaxed) == asked)
        // Each is what its Language & Region says.
        for (name, length, heat) in [
            ("en_US", UnitChoice.Length.miles, UnitChoice.Temperature.fahrenheit), ("de_DE", .kilometers, .celsius),
            ("en_US@measure=metric", .kilometers, .celsius), ("en_US@mu=celsius", .miles, .celsius),
        ] {
            let units = UnitChoice(of: Locale(identifier: name))
            #expect(units.length == length && units.temperature == heat && units.pace == .minutes, "\(name)")
        }
    }

    /// Another version of the app can have a unit that this one doesn't know.
    @Test func whatComesFromAnotherVersionIsRead() throws {
        let read = try JSONDecoder().decode(
            UnitChoice.self, from: Data(#"{"length": "furlongs", "pace": "speed", "wind": "knots"}"#.utf8))
        #expect(read.length == UnitChoice.ofThisDevice.length && read.pace == .speed)
    }

    @Test func theWatchGetsThemWithThePace() {
        let word = HikeLink.Word(pace: .rule.set(byHand: 0.9), units: Self.kilometers)
        #expect(HikeLink.Word(word.context) == word)
        // An older iPhone app only has the pace, and an older watch app only looks for that.
        #expect(HikeLink.Word(HikeLink.context(.rule)).units == nil && HikeLink.pace(in: word.context) == word.pace)
        #expect(HikeLink.Word(["units": "miles"]) == HikeLink.Word())
    }

    private final class Heard: Sendable {
        let all = Mutex<[UnitChoice]>([])
    }
}
