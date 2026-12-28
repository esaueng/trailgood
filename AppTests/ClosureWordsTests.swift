import Foundation
import Testing

@testable import TrailKit

/// Who says that a trail is closed.
struct ClosureWordsTests {
    private static let read = Date(timeIntervalSince1970: 1_798_484_991)
    private static let island = "National Park Service: Isle Royale is closed to all visitors."
    private static let drive = "National Park Service: The drive is closed to vehicles."
    private static let hunt = "U.S. Fish and Wildlife Service: Seasonal closures in the fall due to hunting."

    private func hike(
        _ status: Hike.Access.Status, _ notes: [String] = [], _ reasons: [String] = [], season: [String] = [],
        isRead: Bool = true
    ) -> Hike {
        Hike(
            id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 1,
            access: .init(
                status: status, closedMiles: 1, notes: notes, season: season, asOf: isRead ? Self.read : nil,
                isPlaced: true,
                reasons: reasons), parking: [], sources: [], confidence: .unverified, issues: [],
            lines: [[Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.01, longitude: -83.5)]])
    }
    private func text(_ hike: Hike, days: Double = 0) -> String {
        NoticeText(hike, on: Self.read + days * 86_400).text.replacing("\u{00A0}", with: " ")
    }
    private var day: String { Units.day(Self.read).replacing("\u{00A0}", with: " ") }

    @Test func aClosedParkIsTheParksWord() {
        let closed = hike(.closed, [Self.island], ["Park Closure"])
        #expect(text(closed).hasPrefix("Park closure. Read from the National Park Service on \(day)."))
        #expect(!text(closed).contains("DNR"))
        #expect(closed.access.notes(of: .parks) == ["Isle Royale is closed to all visitors."])
        #expect(closed.access.notes(of: .dnr).isEmpty)
    }

    @Test func theDNRsClosuresAreItsOwn() {
        let harvest = hike(.closed, ["07/21/2025: Intermittent harvest."], ["Temporarily Closed Due To Timber Harvest"])
        #expect(text(harvest).contains("Read from the Michigan DNR on \(day)."))
        #expect(harvest.access.notes(of: .dnr) == ["07/21/2025: Intermittent harvest."])
        #expect(text(hike(.noClosureListed)).hasPrefix("Read from the Michigan DNR on \(day)."))
    }

    /// Where it can be of either, both are named.
    @Test func namesBothWhereTheDataLeavesItOpen() {
        let both = "Read from the Michigan DNR and the National Park Service on \(day)."
        #expect(text(hike(.noClosureListed, [Self.drive])).hasPrefix(both))
        #expect(text(hike(.partlyClosed, [Self.drive], ["Temporarily Closed Due To Trail Washout"])).contains(both))
        #expect(text(hike(.closed, [Self.island, "11/2022: Unsafe bridge."], ["Park Closure"])).contains(both))
        // The park's note is about a road, and the DNR closed the trail without a word on why.
        #expect(text(hike(.closed, [Self.drive], ["Closed"])).contains(both))
    }

    @Test func aNoteAloneSaysNothingOfTheTrail() {
        let noted = hike(.unknown, [Self.drive])
        #expect(NoticeText(noted, on: Self.read).title == "Closures unknown")
        #expect(
            text(noted)
                == "None of our sources says whether this trail is closed, but the National Park Service has a note on closures here. Look at the sign at the start. Read from the National Park Service on \(day)."
        )
        #expect(text(noted, days: 9).hasSuffix("That is long ago, so more may have closed since."))
        // Out of season it is as old.
        let winter = hike(.unknown, [Self.drive], season: ["04/01-11/30"])
        #expect(NoticeText(winter, on: Self.read).title == "Out of season")
        #expect(text(winter).hasSuffix("Read from the National Park Service on \(day)."))
        #expect(text(winter, days: 9).hasSuffix("That is long ago, so more may have closed since."))
        let refuge = text(hike(.unknown, [Self.hunt], isRead: false))
        #expect(refuge.contains("but the U.S. Fish and Wildlife Service has a note on closures here."))
        #expect(!refuge.contains("Read from"))
        #expect(
            text(hike(.unknown, isRead: false))
                == "None of our sources reports closures for this trail. Look at the sign at the start.")
    }
}
