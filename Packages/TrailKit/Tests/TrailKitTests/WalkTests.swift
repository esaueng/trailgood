import Foundation
import Testing

@testable import TrailKit

struct WalkTests {
    private let michigan: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit") ?? .gmt
        return calendar
    }()

    private func hike(
        _ shape: Hike.Shape, _ status: Hike.Access.Status = .noClosureListed, trail: Double = 5, walk: Double? = nil,
        around: Double? = nil, climb: Double? = nil
    ) -> Hike {
        var hike = testHike()
        hike.shape = shape
        hike.access.status = status
        hike.trailMiles = trail
        hike.walkMiles = walk
        hike.circuitMiles = around
        hike.climbFeet = climb
        return hike
    }

    private func date(_ month: Int, _ day: Int) throws -> Date {
        try #require(michigan.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)))
    }

    @Test func oneWayTrailIsWalkedThereAndBack() {
        #expect(
            hike(.oneWay, walk: 0.8, climb: 20).walk == Hike.Walk(kind: .thereAndBack, miles: 1.6, climbFeet: 40))
        #expect(hike(.oneWay, walk: 1).walk?.climbFeet == nil)
        #expect(hike(.loop, walk: 4, climb: 1000).walk?.hours == 2.5)
        #expect(hike(.lollipop, walk: 4).walk?.hours == 2)
        #expect(hike(.nearLoop, walk: 3.4).walk?.isLoop == true)
        #expect(hike(.oneWay, walk: 1).walk?.isLoop == false)
    }

    @Test func hillyAndFlatAreOnlySaidWhereTheClimbIsKnown() {
        #expect(hike(.loop, walk: 4, climb: 0).hilliness == .flat)
        // 800 ft up and as much down in 4 miles are 7.6 %.
        #expect(hike(.loop, walk: 4, climb: 800).hilliness == .hilly)
        #expect(hike(.oneWay, walk: 2, climb: 800).hilliness == .steep)
        #expect(hike(.loop, walk: 4).hilliness == nil)
        #expect(hike(.network, climb: 300).hilliness == nil)
        #expect(hike(.loop, .partlyClosed, walk: 4, climb: 0).hilliness == nil)
    }

    @Test func beginsAtItsParkingItsMarkAndTheEndsOfASingleTrail() {
        func place(_ north: Double) -> Coordinate { Coordinate(latitude: 44 + north / 111_195, longitude: -84) }
        var hike = hike(.oneWay, walk: 1)
        hike.lines = [[place(0), place(800), place(1600)]]
        (hike.parking, hike.mark) = ([], nil)
        #expect(hike.begins(near: place(60), within: 100) && hike.begins(near: place(1690), within: 100))
        #expect(!hike.begins(near: place(800), within: 100) && !hike.begins(near: place(1720), within: 100))
        hike.parking = [Hike.Parking(name: nil, coordinate: place(-300))]
        #expect(hike.begins(near: place(-250), within: 100))
        // The end of each trail of a system is only a junction, or the end of a spur.
        hike.lines.append([place(1600), place(2400)])
        #expect(!hike.begins(near: place(2400), within: 100))
        hike.mark = place(2380)
        #expect(hike.begins(near: place(2400), within: 100))
    }

    /// Mount Ojibway on Isle Royale starts low and Government Peak in the Porcupine Mountains high, so twice the way there is far
    /// off: 280 and 2,440 ft. Along their heights it is 797 and 1,815.
    @Test(arguments: [(1.73, 140.0, 660.0, 800.0), (6.58, 1220, 610, 1830)])
    func theWayBackHasAClimbOfItsOwn(miles: Double, there: Double, back: Double, both: Double) throws {
        var hike = hike(.oneWay, walk: miles, climb: there)
        #expect(hike.walk?.climbFeet == there * 2)
        hike.climbBackFeet = back
        let walk = try #require(hike.walk)
        #expect(walk.climbFeet == both && walk.hours == miles + both / 2000)
        // The estimate and the list have the same.
        hike.isOutline = true
        #expect(hike.walk == walk)
        // It is nothing by itself, and not for a loop.
        hike.climbFeet = nil
        #expect(hike.walk?.climbFeet == nil)
        hike = self.hike(.nearLoop, walk: miles, climb: there)
        hike.climbBackFeet = back
        #expect(hike.walk?.climbFeet == there)
    }

    /// The total of a trail system is never the length of a walk.
    @Test func trailSystemHasAWalkOnlyWhenTheDataHasOne() {
        #expect(hike(.network, trail: 9.8, around: 6.9).walk == Hike.Walk(kind: .around, miles: 6.9))
        #expect(hike(.network, trail: 9.8).walk == nil)
        #expect(hike(.disconnected, trail: 9.8, around: 6.9).walk == nil)
        // A pond's own little loop on an 81-mile trail.
        #expect(hike(.network, trail: 81.4, around: 0.15).walk == nil)
    }

    @Test func moreThanADayIsNotOneWalk() {
        #expect(hike(.oneWay, walk: 9.5).walk?.miles == 19)
        #expect(hike(.oneWay, walk: 70.2).walk == nil)
        #expect(hike(.network, trail: 32.2, around: 25.1).walk == nil)
    }

    @Test(arguments: [Hike.Access.Status.closed, .partlyClosed, .rerouted])
    func noWalkWhereSomethingIsClosed(status: Hike.Access.Status) {
        #expect(hike(.loop, status, walk: 4).walk == nil)
        #expect(hike(.network, status, around: 4).walk == nil)
    }

    @Test func readsSeasons() throws {
        let summer = try #require(Hike.Season("04/01-11/30"))
        #expect(summer.from == Hike.Season.Day(month: 4, day: 1))
        #expect(summer.to == Hike.Season.Day(month: 11, day: 30))
        #expect(try summer.contains(date(4, 1), in: michigan))
        #expect(try summer.contains(date(11, 30), in: michigan))
        #expect(try !summer.contains(date(3, 31), in: michigan))
        #expect(try !summer.contains(date(12, 1), in: michigan))
        let winter = try #require(Hike.Season("12/01-03/31"))
        #expect(try winter.contains(date(12, 27), in: michigan))
        #expect(try winter.contains(date(1, 1), in: michigan))
        #expect(try !winter.contains(date(7, 1), in: michigan))
        for text in ["", "summer", "13/01-14/30", "04/01"] { #expect(Hike.Season(text) == nil, "\(text)") }
    }

    /// The order of the closures table in DESIGN.md.
    @Test func saysWhatMattersMostFirst() throws {
        let (summer, winter) = (try date(7, 1), try date(12, 27))
        var hike = hike(.loop, .unknown, walk: 1)
        #expect(hike.notice(on: winter, in: michigan) == .closuresUnknown)
        hike.access.season = ["04/01-11/30"]
        #expect(hike.notice(on: winter, in: michigan) == .outOfSeason)
        #expect(hike.notice(on: summer, in: michigan) == .closuresUnknown)
        hike.access.status = .noClosureListed
        #expect(hike.notice(on: winter, in: michigan) == .outOfSeason)
        #expect(hike.notice(on: summer, in: michigan) == .noClosureListed)
        hike.access.season.append("all year")
        #expect(hike.notice(on: winter, in: michigan) == .noClosureListed)
        for (status, notice) in [
            (Hike.Access.Status.closed, Hike.Notice.closed), (.partlyClosed, .partlyClosed), (.rerouted, .rerouted),
        ] {
            hike.access.season = ["04/01-11/30"]
            hike.access.status = status
            #expect(hike.notice(on: winter, in: michigan) == notice)
        }
    }

    @Test func measuresToTheLineAndNotOnlyItsPoints() {
        var hike = testHike([[at(0, 0), at(4000, 0)]])
        #expect(abs(hike.distance(from: at(2000, 300)) - 300) < 1)
        #expect(abs(hike.distance(from: at(-400, 300)) - 500) < 1)
        hike.parking = [.init(coordinate: at(-400, 200)), .init(coordinate: at(4400, 0))]
        #expect(abs(hike.distance(from: at(-400, 300)) - 100) < 1)
        #expect(hike.parking(from: at(3000, 0)) == hike.parking[1])
        #expect(hike.parking(from: nil) == hike.parking[0])
        #expect(hike.start == at(-400, 200))
        hike.parking = []
        #expect(hike.start == at(0, 0))
    }
}
