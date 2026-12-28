import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeOutlineTests {
    private func branch(_ walked: Double, act: Double? = nil, wentOn: Bool? = nil, _ side: HikeSide) -> HikeBranch {
        let hike = HikeOutline(id: UUID(), startedAt: 0, stretches: [], fixes: 0, pauses: [])
        var branch = HikeBranch(hike, and: hike, walked: walked, side: side)
        (branch.lastAct, branch.wentOn) = (act, wentOn)
        return branch
    }

    /// Exactly one of the two wins, whichever side asks.
    private func winner(_ phone: HikeBranch, _ watch: HikeBranch) -> HikeSide {
        #expect(phone.wins(over: watch) != watch.wins(over: phone))
        return phone.wins(over: watch) ? .phone : .watch
    }

    @Test func theOneThatWalkedFurtherIsTheHike() {
        #expect(winner(branch(0, wentOn: true, .phone), branch(3000, wentOn: false, .watch)) == .watch)
        #expect(winner(branch(3000, .phone), branch(2900, act: 5, .watch)) == .phone)
    }

    @Test func aSmallDifferenceSaysNothing() {
        // Then what the hiker said last.
        #expect(winner(branch(1000, act: 10, .phone), branch(1040, act: 20, .watch)) == .watch)
        #expect(winner(branch(1000, act: 10, .phone), branch(1040, .watch)) == .phone)
        // Then the one that just went on.
        #expect(winner(branch(1000, wentOn: false, .phone), branch(960, wentOn: true, .watch)) == .watch)
        #expect(winner(branch(1000, .phone), branch(1040, .watch)) == .phone)
    }

    @Test func aHandedHikeIsTheVerySame() throws {
        var hike = testHike([[at(0, 0), at(1000, 0)], [at(0, 100), at(300.123, 77.7)]])
        hike.access = .init(
            status: .partlyClosed, closedMiles: 0.2, notes: ["Bridge out"], season: ["04/01-11/30"],
            asOf: Date(timeIntervalSince1970: 1_700_000_000), isPlaced: true, reasons: ["Bridge"])
        hike.sections = [
            .init(kind: .closed, lines: [[at(300, 0), at(400, 0)]]),
            .init(kind: .reroute, lines: [[at(1, 2), at(3, 4)]]),
        ]
        hike.route = Route(name: "Mine", savedAt: 5, line: [at(0, 0), at(500.5, 0)], walkedOn: UUID())
        hike.ownStretches = [[at(7, 7), at(8, 9)]]
        hike.privateLand = PrivateLand([hike.lines[0]], others: [hike.lines[1]])
        hike.heights = TrailHeights(lines: hike.lines, text: "abc def")
        hike.parking = [.init(name: "Lot", coordinate: at(5, 5))]
        let recording = HikeRecording(hike: hike, startedAt: 12.5, edition: 7, pace: .rule)
        let paper = try HikePaper(.hike, HandedHike(hike, recording))
        let back: HandedHike = try paper.value()
        #expect(back.recording == recording && back.hike.route == hike.route)
        #expect(back.hike.privateLand?.split(hike.lines[0]).mayBePrivate.count == 1)
        #expect(back.hike.privateLand?.split(hike.lines[1]).mayBePrivate.isEmpty == true)
        var (here, there) = (hike, back.hike)
        (here.privateLand, there.privateLand) = (nil, nil)
        #expect(here == there)
        #expect(HikePaper(.hike, data: paper.data).tag == paper.tag)
    }

    @Test func linesArePackedExactly() {
        let short = [
            [Coordinate(latitude: 45.1234567, longitude: -83.7654321), .init(latitude: 45.1, longitude: -83)], [],
        ]
        let long = [[Coordinate(latitude: 45.123456789012, longitude: -83.1)]]
        for lines in [short, long, [], [[]]] { #expect(PackedLines.unpack(PackedLines.pack(lines)) == lines) }
        let data = PackedLines.pack(short)
        for count in 0..<data.count { #expect(PackedLines.unpack(data.prefix(count)) == nil) }
    }

    /// Nothing that the other device knows to be closed is open here.
    @Test func closuresAroundAreJoined() throws {
        func around(_ closed: [[Coordinate]]) -> Surroundings {
            var hike = testHike()
            hike.sections = [.init(kind: .closed, lines: closed)]
            return Surroundings([hike], around: at(0, 0), within: 3000, read: nil)
        }
        let (mine, theirs) = (around([[at(100, 0), at(200, 0)]]), around([[at(500, 0), at(600, 0)]]))
        let sent: Surroundings = try HikePaper(.around, theirs).value()
        let closed = mine.and(sent).hike(named: "", withTrails: true).lines(.closed)
        #expect(Set(closed) == [[at(100, 0), at(200, 0)], [at(500, 0), at(600, 0)]])
        #expect(mine.and(sent).hike(named: "", withTrails: true).lines.count == 1)
    }

    /// Something that a newer app says, and this one doesn't know.
    @Test func nonsenseIsNoWord() {
        #expect((try? HikeWord(encoded: Data("hello".utf8))) == nil)
        #expect((try? HikeWord(encoded: Data())) == nil)
    }
}
