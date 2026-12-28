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

    private func figures(
        _ tracker: HikeTracker, wantsWayBack: Bool = false, isLocated: Bool = true, at now: Double
    ) -> [HikeFigures.Figure] {
        let guidance = Guidance(tracker, on: Self.hike, facing: 0, wantsWayBack: wantsWayBack, walksOn: false)
        let estimate = guidance.forecast.map { Estimate($0, at: now) }
        return Units.$inTest.withValue(UnitsTests.miles) {
            HikeFigures(guidance, estimate, tracker, duration: now, isLocated: isLocated).all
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

    /// The location was turned off on the way. What was left then can be long gone.
    @Test func withoutTheLocationNothingIsGuessed() throws {
        let tracker = try walked(1600)
        for wantsWayBack in [false, true] {
            let all = figures(tracker, wantsWayBack: wantsWayBack, isLocated: false, at: 1600)
            #expect(all.map(\.name) == ["hiked", "time", "back"])
        }
    }

    // MARK: The small sign

    private func sign(
        _ tracker: HikeTracker, on hike: Hike = Self.hike, wantsWayBack: Bool = false, walksOn: Bool = false,
        caution: Caution? = nil
    ) -> SmallSign? {
        var guidance = Guidance(tracker, on: hike, facing: 0, wantsWayBack: wantsWayBack, walksOn: walksOn)
        guidance.caution = caution
        return Units.$inTest.withValue(UnitsTests.miles) { SmallSign(guidance, BandText(guidance, nil)) }
    }

    @Test func whileAllIsWellTheSignIsSmall() throws {
        let along = try #require(sign(try walked(1600)))
        #expect(along.title == "On the trail" && along.text.map(plain) == "1.0 of 3.5 mi")
        #expect(!along.isHigh && !along.leads)
        let start = sign(try walked(0))
        #expect(start?.text == "You’re at the start")
        // Without a walk the numbers on the sheet say all there is.
        let free = try #require(sign(try walked(1600, hasCourse: false)))
        #expect(free.title == "On the trail" && free.text == nil)
        let back = try #require(sign(try walked(1600), wantsWayBack: true))
        #expect(back.title == "Turn around" && back.text == "Follow the yellow line" && back.leads && back.isHigh)
    }

    @Test func whatMattersIsNeverSmall() throws {
        let tracker = try walked(1600)
        var paused = tracker
        paused.pause(at: 1601)
        #expect(sign(paused) == nil)
        #expect(sign(tracker, caution: .battery(0.2, back: nil)) == nil)
        // Nobody has seen the hiker yet, or for a while.
        #expect(sign(HikeTracker(graph: TrailGraph(lines: [Self.line]), startedAt: 0)) == nil)
        var lost = tracker
        _ = lost.tick(at: 1700)
        #expect(sign(lost) == nil)
        // The end of the walk asks for something.
        let end = sign(try walked(5558))
        #expect(end == nil)
    }

    /// A closed part 300 m ahead, and one that nobody can place.
    @Test func aClosureIsNeverSmall() throws {
        let part = [Coordinate(latitude: 45 + 1900 / 111_195, longitude: -83.5), Self.line[1]]
        var tracker = HikeTracker(graph: TrailGraph(lines: [Self.line], closed: [part]), startedAt: 0)
        for second in stride(from: 0.0, through: 1880, by: 2) {
            tracker.ingest(
                GPSFix(
                    t: second, latitude: 45 + second / 111_195, longitude: -83.5, horizontalAccuracy: 5, speed: 1,
                    course: 0))
        }
        #expect(sign(tracker) == nil)
        var hike = Self.hike
        hike.access.status = .partlyClosed
        let near = sign(try walked(1600), on: hike)
        #expect(hike.hasUnplacedClosure && near == nil)
    }

    // MARK: Without a trail

    /// So many metres north at 1 m/s, and then, after a gap in which nobody knows where they went, 1 km further.
    private func roamed(_ metres: Double, withGap: Bool = false, closed: [[Coordinate]] = []) -> HikeTracker {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        tracker.lookOut(on: TrailGraph(lines: closed, closed: closed))
        func go(from begin: Double, at time: Double, for metres: Double) {
            for second in stride(from: 0, through: metres, by: 2) {
                tracker.ingest(
                    GPSFix(
                        t: time + second, latitude: 45 + (begin + second) / 111_195, longitude: -83.5,
                        horizontalAccuracy: 5, speed: 1, course: 0))
            }
        }
        go(from: 0, at: 0, for: metres)
        if withGap { go(from: metres + 1000, at: metres + 900, for: 40) }
        return tracker
    }

    private static let free = Hike.withoutTrail(named: "Hike")

    @Test func withoutATrailItSavesAndLeadsBack() throws {
        let tracker = roamed(1600)
        let small = try #require(sign(tracker, on: Self.free))
        #expect(small.title == "Hiking" && small.text == nil && small.tone == .ink)
        #expect(sign(roamed(0), on: Self.free)?.text == "You’re at the start")
        let back = try #require(sign(tracker, on: Self.free, wantsWayBack: true))
        #expect(back.title == "Turn around" && back.leads && back.tone == .green)
        #expect(figures(tracker, at: 1600).map(\.name) == ["hiked", "time", "back"])
        #expect(figures(tracker, at: 1600).map { plain($0.value) } == ["1.0 mi", "0:26", "1.0 mi"])
        let line = band(tracker).line.map(plain)
        #expect(line?.hasPrefix("1.0 mi back, the way you came.") == true, "\(line ?? "")")
    }

    private func band(_ tracker: HikeTracker) -> BandText {
        let guidance = Guidance(tracker, on: Self.free, facing: 0, wantsWayBack: false, walksOn: false)
        return Units.$inTest.withValue(UnitsTests.miles) { BandText(guidance, nil) }
    }

    @Test func withoutAWayBackItSaysWhereTheStartIs() throws {
        let tracker = roamed(600, withGap: true)
        #expect(tracker.wayBack == nil)
        let start = "The start is 1.0 mi behind you, in a straight line."
        let small = try #require(sign(tracker, on: Self.free))
        #expect(small.text.map(plain) == start && small.isHigh && !small.leads)
        #expect(band(tracker).line.map(plain) == "We can’t lead you back the way you came. \(start)")
        #expect(figures(tracker, at: 1600).last?.spoken == "Not known, back")
    }

    @Test func aClosedPartNearAHikerWithoutATrailIsNeverSmall() {
        let part = [Coordinate(latitude: 45.006, longitude: -83.5), Coordinate(latitude: 45.02, longitude: -83.5)]
        let near = roamed(630, closed: [part])
        #expect(sign(near, on: Self.free) == nil)
        #expect(band(near).title == "Closed part nearby" && band(near).tone == .amber)
        #expect(
            band(near).line.map(plain)
                == "Stay off it, and follow posted signs. Closed part 120 ft straight ahead.")
        let on = roamed(900, closed: [part])
        #expect(sign(on, on: Self.free) == nil)
        #expect(band(on).title == "This part is closed" && band(on).tone == .red)
    }

    @Test func aHikeWithoutATrailHasNoNameInASentence() {
        #expect(HikeRecording(hike: Self.free, startedAt: 0).yourHike == "your hike")
        #expect(HikeRecording(hike: Self.hike, startedAt: 0).yourHike == "your hike on Test")
    }

    // MARK: The time

    @Test func theTimeSaysHowSureItIs() throws {
        let forecast = TimeForecast(walking: 2400, breaks: 0, shortest: 2150, longest: 2650, isClimbKnown: true)
        let times = Units.$inTest.withValue(UnitsTests.miles) {
            HikeTimes(
                Estimate(forecast, at: 0), HikeTracker(graph: TrailGraph(lines: []), startedAt: 0), duration: 5700,
                at: 0)
        }
        #expect(times.toGo.map(plain) == "40 min to go" && times.range.map(plain) == "35 to 45 min")
        #expect(plain(times.walked) == "1 h 35 min" && times.average == nil)
        let tracker = try walked(1600)
        let none = Units.$inTest.withValue(UnitsTests.miles) { HikeTimes(nil, tracker, duration: 60, at: 0) }
        #expect(none.toGo == nil && none.range == nil && none.average == "26:45")
        #expect(none.averageSpoken == "26 minutes 45 seconds a mile")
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
        return try #require(
            await forecasts.weather(at: WeatherTests.place, during: time, since: .now, from: WeatherTests.place))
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
