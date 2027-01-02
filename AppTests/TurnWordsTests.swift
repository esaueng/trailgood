import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// What the band and the small sign say of the next turn.
struct TurnWordsTests {
    private static let line = [
        Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.05, longitude: -83.5),
    ]
    private static let hike = Hike(
        id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 3.5,
        access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
        confidence: .unverified, issues: [], lines: [line])

    private func plain(_ text: String?) -> String? { text?.replacing("\u{00A0}", with: " ") }
    private func said<T>(_ make: () throws -> T) rethrows -> T {
        try Units.$inTest.withValue(UnitsTests.miles, operation: make)
    }

    private func turn(_ way: Turns.Way, in distance: Double, onto: String? = nil) -> NextTurn {
        NextTurn(way: way, distance: distance, onto: onto, place: Self.line[0])
    }

    /// Up the trail for a mile.
    private func guidance(
        _ turn: NextTurn?, caution: Caution? = nil, wantsWayBack: Bool = false, aside: Double = 0
    ) -> Guidance {
        var tracker = HikeTracker(
            graph: TrailGraph(lines: [Self.line]), startedAt: 0, course: RouteCourse(Self.line, kind: .oneWay))
        for second in stride(from: 0.0, through: 1600, by: 2) {
            let off = second > 1400 ? aside / 78_600 : 0
            tracker.ingest(
                GPSFix(
                    t: second, latitude: 45 + second / 111_195, longitude: -83.5 + off, horizontalAccuracy: 5, speed: 1,
                    course: 0))
        }
        // The hiker faces the other way, and the arrow still shows how the walk goes on.
        var guidance = Guidance(tracker, on: Self.hike, facing: 180, wantsWayBack: wantsWayBack, walksOn: false)
        (guidance.caution, guidance.turn) = (caution, turn)
        return guidance
    }

    @Test func theBandSaysWhereToTurn() {
        said {
            func band(_ turn: NextTurn) -> BandText { BandText(guidance(turn), nil) }
            let far = band(turn(.left, in: 644, onto: "Shore Trail"))
            #expect(plain(far.title) == "Left in 0.4 mi" && far.tone == .green)
            #expect(far.sign == .arrow && far.turn == -90)
            #expect(plain(far.line)?.hasPrefix("Onto Shore Trail. 1.0 of 3.5 mi along it.") == true)
            #expect(plain(band(turn(.left, in: 73)).title) == "Left in 240 ft")
            #expect(plain(band(turn(.left, in: 73)).line)?.hasPrefix("1.0 of 3.5 mi along it.") == true)
            for (way, title, arrow) in [
                (Turns.Way.left, "Turn left", -90.0), (.right, "Turn right", 90), (.keepLeft, "Keep left", -45),
                (.keepRight, "Keep right", 45), (.straight, "Go straight on", 0), (.around, "Turn around", 180),
            ] {
                let here = band(turn(way, in: 8))
                #expect(here.title == title && here.turn == arrow && here.sign == .arrow)
            }
        }
    }

    /// Where words could be taken for another trail there is no arrow either.
    @Test func whereItIsNotClearTheMapSaysIt() {
        said {
            let look = BandText(guidance(turn(.look, in: 60)), nil)
            #expect(look.title == "Look at the map" && look.sign == nil && look.tone == .green)
            #expect(plain(look.line)?.hasPrefix("In 200 ft. Follow the green line.") == true)
            #expect(BandText(guidance(turn(.look, in: 5)), nil).line?.hasPrefix("Follow the green line.") == true)
        }
    }

    /// Whatever else there is to say goes first, and nearly all of it takes the turn away.
    @Test func aTurnNeverGoesBeforeAWarning() {
        said {
            let near = turn(.right, in: 73)
            for other in [guidance(near, wantsWayBack: true), guidance(near, aside: 100)] {
                #expect(other.turn == nil, "\(other.now)")
                #expect(!BandText(other, nil).title.contains("Right in"))
            }
            let low = Caution.battery(0.25, back: 2100)
            let band = BandText(guidance(near, caution: low), nil)
            #expect(band.title == low.title && band.tone == .amber && band.sign == nil)
            #expect(plain(band.line) == "25% left. The way back takes about 35 min. Right in 240 ft.")
            // One that is far away can wait.
            #expect(
                plain(BandText(guidance(turn(.right, in: 500), caution: low), nil).line)?.contains("Right") == false)
        }
    }

    /// VoiceOver says it when it comes, when it is near and when it is here, and not at every step.
    @Test func itIsNotSaidAtEveryStep() {
        said {
            let all = stride(from: 700.0, through: 0, by: -10).map {
                BandText(guidance(turn(.left, in: $0)), nil).news
            }
            #expect(Set(all).count == 3 && !all.contains(nil))
        }
    }

    @Test func theSmallSignShowsItToo() throws {
        try said {
            func sign(_ turn: NextTurn?, _ caution: Caution? = nil) -> SmallSign? {
                let guidance = guidance(turn, caution: caution)
                return SmallSign(guidance, BandText(guidance, nil))
            }
            let far = try #require(sign(turn(.left, in: 644, onto: "Shore Trail")))
            #expect(plain(far.title) == "Left in 0.4 mi" && far.sign == .arrow && far.turn == -90)
            #expect(plain(far.text) == "1.0 of 3.5 mi" && far.isHigh && !far.leads)
            // Close to it that is the thing to know, also with nothing but the numbers on the screen.
            let near = try #require(sign(turn(.left, in: 73, onto: "Shore Trail")))
            #expect(near.leads && near.text == "Onto Shore Trail")
            #expect(sign(nil)?.leads == false && sign(nil)?.isHigh == false)
            #expect(sign(turn(.left, in: 73), .battery(0.1, back: nil)) == nil, "A warning is never small")
        }
    }

    @Test func theUnitsAreThoseOfTheHiker() {
        Units.$inTest.withValue(UnitsTests.kilometers) {
            #expect(plain(TurnWords(turn(.left, in: 73)).title) == "Left in 70 m")
            #expect(plain(TurnWords(turn(.keepRight, in: 644)).title) == "Keep right in 0.6 km")
        }
    }
}
