import CryptoKit
import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// What the sheet says during a hike.
@MainActor
struct HikeFiguresTests {
    private static let line = [
        Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.05, longitude: -83.5),
    ]
    private static let hike = Hike(
        id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 3.5,
        access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
        confidence: .unverified, issues: [], lines: [line])

    /// So many metres along a trail of 5.5 km, at 1 m/s.
    private func walked(_ metres: Double, hasCourse: Bool = true) throws -> HikeTracker {
        let whole: RouteCourse = try #require(RouteCourse(Self.line, kind: .oneWay))
        let course = hasCourse ? whole : nil
        var tracker = HikeTracker(graph: TrailGraph(lines: [Self.line]), startedAt: 0, course: course)
        for second in stride(from: 0, through: metres, by: 2) {
            tracker.ingest(
                GPSFix(
                    t: second, latitude: 45 + second / 111_195, longitude: -83.5, horizontalAccuracy: 5, speed: 1,
                    course: 0))
        }
        return tracker
    }

    private func figures(_ tracker: HikeTracker, wantsWayBack: Bool = false, at now: Double) -> [HikeFigures.Figure] {
        let guidance = Guidance(tracker, on: Self.hike, facing: 0, wantsWayBack: wantsWayBack, walksOn: false)
        let estimate = guidance.forecast.map { Estimate($0, at: now) }
        return Units.$inTest.withValue(UnitsTests.miles) {
            HikeFigures(guidance, estimate, tracker, duration: now).all
        }
    }

    private func plain(_ text: String) -> String { text.replacing("\u{00A0}", with: " ") }

    @Test func alongAWalkItIsLeftFinishAndPace() throws {
        let all = figures(try walked(1600), at: 1600)
        #expect(all.map(\.name) == ["left", "finish, about, on level ground", "your pace, a mile"])
        #expect(plain(all[0].value) == "2.5 mi" && all[0].spoken == "2.5 miles, left")
        #expect(all[2].value == "26:45" && all[2].spoken == "26 minutes 45 seconds a mile, your pace, a mile")
    }

    @Test func onTheWayBackItIsBackThereAndPace() throws {
        let all = figures(try walked(1600), wantsWayBack: true, at: 1600)
        #expect(all.map(\.name) == ["back", "there, about, on level ground", "your pace, a mile"])
        #expect(plain(all[0].value) == "1.0 mi" && all[1].value.contains(":"))
    }

    @Test func withoutAWalkItIsWhatIsSure() throws {
        let all = figures(try walked(1600, hasCourse: false), at: 1600)
        #expect(all.map(\.name) == ["hiked", "time", "back"])
        #expect(plain(all[0].value) == "1.0 mi" && all[1].value == "0:26" && plain(all[2].value) == "1.0 mi")
        // Nobody has seen the hiker yet.
        let none = HikeTracker(graph: TrailGraph(lines: [Self.line]), startedAt: 0)
        #expect(figures(none, at: 10).last?.spoken == "Not known, back")
    }

    @Test func rightAfterABreakThePaceIsADash() throws {
        var tracker = try walked(1600)
        tracker.pause(at: 1601)
        #expect(figures(tracker, at: 1602).map(\.name) == ["hiked", "time", "back"])
        tracker.goOn(at: 1700)
        for second in stride(from: 1702.0, through: 1720, by: 2) {
            tracker.ingest(
                GPSFix(
                    t: second, latitude: 45 + (second - 100) / 111_195, longitude: -83.5, horizontalAccuracy: 5,
                    speed: 1))
        }
        let all = figures(tracker, at: 1720)
        #expect(all[2].value == "–" && all[2].spoken == "Not known, your pace, a mile" && all[0].name == "left")
    }

    @Test func theTimeSaysHowSureItIs() throws {
        let forecast = TimeForecast(walking: 2400, breaks: 0, shortest: 2150, longest: 2650, isClimbKnown: true)
        let times = Units.$inTest.withValue(UnitsTests.miles) {
            HikeTimes(
                Estimate(forecast, at: 0), HikeTracker(graph: TrailGraph(lines: []), startedAt: 0), duration: 5700,
                at: 0)
        }
        #expect(times.toGo.map(plain) == "40 min to go" && times.range.map(plain) == "35 to 45 min")
        #expect(times.walked == "1:35" && times.average == nil)
        let none = HikeTimes(nil, try walked(1600), duration: 60, at: 0)
        #expect(none.toGo == nil && none.range == nil && none.average != nil)
    }

    // MARK: What is ahead

    private func weather(_ change: (inout TestWeather) -> Void) async throws -> HikeWeather {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = Curve25519.Signing.PrivateKey()
        var weather = TestWeather(now: WeatherTests.now)
        change(&weather)
        try weather.write(to: root.appending(path: "Server"), key: key)
        let forecasts = Forecasts(
            .forTests(
                root: root.appending(path: "Phone"), from: root.appending(path: "Server"),
                key: SigningKey(id: "test", base64: key.publicKey.rawRepresentation.base64EncodedString())!))
        await forecasts.look()
        let time = DateInterval(start: WeatherTests.now, duration: 12 * 3600)
        return try #require(await forecasts.weather(at: WeatherTests.place, during: time))
    }

    @Test func whatIsAheadComesInItsOrder() async throws {
        let now = WeatherTests.now
        let weather = try await weather { ($0.chance, $0.thunder) = ({ $0 == 3 ? 70 : 0 }, { $0 == 5 ? 40 : 0 }) }
        let all = Upcoming.all(
            at: now, place: WeatherTests.place, weather: weather, finish: now.addingTimeInterval(4 * 3600),
            isBack: false)
        #expect(all.map(\.kind) == [.rain, .end, .thunder, .sunset])
        #expect(all.map(\.title) == ["Rain", "End of the walk", "Thunder possible", "Sunset"])
        #expect(all[0].time == "about \(Units.hour(WeatherTests.hour(3)))")
        #expect(!all[3].time.contains("about"))
        // Without weather and an end there is still the sun, and at night not even that.
        let little = Upcoming.all(at: now, place: WeatherTests.place, weather: nil, finish: nil, isBack: true)
        #expect(little.map(\.kind) == [.sunset])
        let night = Upcoming.all(
            at: now.addingTimeInterval(12 * 3600), place: WeatherTests.place, weather: nil, finish: nil, isBack: true)
        #expect(night.isEmpty)
    }
}
