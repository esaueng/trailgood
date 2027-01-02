import Foundation
import Testing
import UserNotifications
import WaterKit

@testable import TrailKit

/// The warnings to choose, and what they say.
@MainActor
struct WarningTests {
    private static let line = [
        Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.05, longitude: -83.5),
    ]
    private static let hike = Hike(
        id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 3.5,
        access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
        confidence: .unverified, issues: [], lines: [line])
    private let time = WeatherTests.hour(3)
    private var hour: DateInterval { DateInterval(start: time, duration: 3600) }

    private func plain(_ text: String?) -> String? { text?.replacing("\u{00A0}", with: " ") }
    private func said<T>(_ make: () throws -> T) rethrows -> T {
        try Units.$inTest.withValue(UnitsTests.miles, operation: make)
    }

    /// Up the trail, and then so many metres beside it.
    private func guidance(aside: Double = 0, follows: Bool = false, _ caution: Caution) -> Guidance {
        let course = follows ? RouteCourse(Self.line, kind: .oneWay) : nil
        var tracker = HikeTracker(graph: TrailGraph(lines: [Self.line]), startedAt: 0, course: course)
        for second in stride(from: 0.0, through: 900, by: 2) {
            let off = second > 700 ? aside / 78_600 : 0
            tracker.ingest(
                GPSFix(
                    t: second, latitude: 45 + second / 111_195, longitude: -83.5 + off, horizontalAccuracy: 5, speed: 1,
                    course: 0))
        }
        var guidance = Guidance(tracker, on: Self.hike, facing: 0, wantsWayBack: false, walksOn: false)
        guidance.caution = caution
        return guidance
    }

    @Test func theBandSaysItWhileAllIsWell() {
        said {
            let band = BandText(guidance(.battery(0.25, back: 2100)), nil)
            #expect(band.tone == .amber && band.sign == nil && band.title == "iPhone battery is low")
            #expect(plain(band.line) == "25% left. The way back takes about 35 min.")
            let without = BandText(guidance(.battery(0.25, back: nil)), nil)
            #expect(without.line == "25% left.")
        }
    }

    @Test func offTheTrailGoesFirst() {
        said {
            let caution = Caution.rain(within: hour, kinds: [.rain], made: time, back: nil)
            let band = BandText(guidance(aside: 100, caution), nil)
            #expect(band.title == "Off the trail" && band.line?.hasSuffix("\(caution.title).") == true)
        }
    }

    @Test func theWordsSayWhatIsKnown() {
        said {
            let dark = Caution.dark(at: time, back: 2100)
            #expect(dark.title.hasPrefix("Dark at about ") && plain(dark.line) == "The way back takes about 35 min.")
            #expect(Caution.dark(at: time, back: nil).line == "That’s in about as long as you’ve been out.")
            let rain = Caution.rain(within: hour, kinds: [.rain, .snow], made: time, back: nil)
            #expect(rain.title.hasPrefix("Rain or snow at about ") && rain.line.hasPrefix("Forecast from "))
            #expect(Caution.thunder(within: hour, made: time, back: nil).title.hasPrefix("Thunder possible at about "))
            // Later on the forecast has only one chance for six hours.
            let long = DateInterval(start: time, duration: 6 * 3600)
            let between = "between \(Units.hour(long.start)) and \(Units.hour(long.end))"
            #expect(Caution.thunder(within: long, made: time, back: nil).title == "Thunder possible \(between)")
            #expect(Caution.rain(within: long, kinds: [.rain], made: time, back: nil).title == "Rain likely \(between)")
        }
    }

    // MARK: Choosing

    @Test func aClosedPartCanNotBeTurnedOff() {
        let none = WarningChoices(offTrail: false, dark: false, rain: false, turns: false, battery: false, sound: false)
        #expect(none.kinds.isEmpty && !none.wants(.offTrail) && !none.wants(.offRoute))
        #expect(none.wants(.nearClosed) && none.wants(.onClosed) && none.wants(.gpsLost))
        #expect(none.summary == "Only for closed parts" && WarningChoices().summary == "On")
        #expect(WarningChoices(rain: false).summary == "4 of 5 on" && WarningChoices(sound: false).summary == "On")
    }

    @Test func whatAnotherVersionDoesNotSayIsOn() throws {
        let read = try JSONDecoder().decode(WarningChoices.self, from: Data(#"{"dark":false,"new":3}"#.utf8))
        #expect(read == WarningChoices(dark: false))
        let word = HikeLink.Word(warnings: WarningChoices(battery: false))
        #expect(HikeLink.Word(word.context).warnings == WarningChoices(battery: false))
        #expect(HikeLink.Word([:]).warnings == nil)
        let turns = HikeLink.Word(warnings: WarningChoices(turns: false))
        #expect(HikeLink.Word(turns.context).warnings == WarningChoices(turns: false))
    }

    // MARK: Telling

    @Test func eachKindHasItsOwnNotification() {
        let cautions: [Caution] = [
            .dark(at: time, back: nil), .thunder(within: hour, made: time, back: nil), .battery(0.1, back: nil),
        ]
        let ids = cautions.compactMap { Warning($0).notification?.identifier }
        #expect(Set(ids + ["closure", "hike", "try"]).count == 6)
        #expect(!Warning(cautions[0]).isGoodNews && !Warning(cautions[0]).isClosure)
    }

    @Test func aTurnIsNoWarning() throws {
        var guidance = guidance(follows: true, .battery(0.1, back: nil))
        guidance.caution = nil
        guidance.turn = NextTurn(way: .left, distance: 73, onto: "Shore Trail", place: Self.line[0])
        let turn = said { Warning(turn: guidance) }
        let request = try #require(turn.notification)
        #expect(plain(request.content.title) == "Left in 240 ft" && request.content.body == "Onto Shore Trail.")
        #expect(request.identifier == "turn" && request.content.sound == Announcer.turnSound)
        #expect(turn.isTurn && !turn.isClosure && turn.caution == nil && turn.event == nil)
        #expect(Announcer.turnSound != Announcer.sound)
    }

    /// A closure nobody can place says no more than that, and nothing says that a trail is open.
    @Test func whatIsClosedAsAWholeIsAWarningToo() throws {
        var hike = Hike.withoutTrail(named: "Test")
        hike.access.status = .partlyClosed
        let tracker = HikeTracker(withoutTrailFrom: 0)
        let guidance = Guidance(tracker, on: hike, facing: nil, wantsWayBack: false, walksOn: false)
        let some = Warning(shut: hike, guidance, nil)
        #expect(some.isClosure && some.notification?.identifier == "closure" && !some.isGoodNews)
        #expect(some.notification?.content.title == "Partly closed")
        #expect(
            some.notification?.content.body
                == "A part of this trail is closed. We can’t show where on the map. Follow the signs there.")
        (hike.access.status, hike.access.isPlaced) = (.closed, true)
        let all = Warning(shut: hike, guidance, nil)
        #expect(all.isClosure && all.notification?.content.title == "This trail is closed")
        #expect(all.notification?.content.body == "Follow posted signs.")
    }

    @Test func aTrySaysThatItIsOne() throws {
        let content = try #require(said { Warning.tried.notification?.content })
        #expect(content.title == "Off the trail" && content.body.hasPrefix("This is only a try."))
        #expect(Warning.tried.isTry && content.sound != nil && !Warning.tried.isClosure)
        #expect(BandText.tried.tone == .amber && BandText.tried.sign == .arrow)
    }

    /// Without any sound iOS wouldn't vibrate either.
    @Test func withoutSoundItStillVibrates() {
        let before = WarningChoices.choice.value
        defer { WarningChoices.choice.value = before }
        WarningChoices.choice.value.sound = true
        let loud = Announcer.sound
        WarningChoices.choice.value.sound = false
        #expect(Warning(.battery(0.1, back: nil)).notification?.content.sound == Announcer.sound)
        #expect(Announcer.sound != loud)
    }
}
