import Foundation
import Testing

@testable import TrailKit

/// What the map of all trails says of closures without a word, at every distance.
struct TrailLookTests {
    private static func line(_ status: Hike.Access.Status, mayBePrivate: Bool = false) throws -> TrailLine {
        var hike = Hike.withoutTrail(named: "a")
        hike.id = "a"
        hike.lines = [[Coordinate(latitude: 45, longitude: -85), Coordinate(latitude: 45.1, longitude: -85)]]
        hike.access.status = status
        hike.mayBePrivate = mayBePrivate ? "no_public_owner_found" : nil
        return try #require(TrailLine.once([hike]).first)
    }

    private static func looks(_ line: TrailLine, _ all: [TrailLook]) -> [String] {
        all.filter { NSPredicate(format: $0.rule).evaluate(with: line.attributes) }.map(\.part)
    }

    /// No name is on the map from far out, and there a trail that is closed somewhere looked like any other.
    @Test func aTrailThatIsClosedSomewhereNeverLooksLikeOneWithoutAClosure() throws {
        let (none, somewhere, closed) = (
            try Self.line(.noClosureListed), try Self.line(.partlyClosed), try Self.line(.closed)
        )
        #expect(Self.looks(none, TrailLook.far) == [""])
        #expect(Self.looks(somewhere, TrailLook.far) == ["-closed"])
        #expect(Self.looks(closed, TrailLook.far) == ["-closed"])
        // With room for pieces it looks like neither.
        #expect(Self.looks(none, TrailLook.near) == [""])
        #expect(Self.looks(somewhere, TrailLook.near) == ["-partly", "-partly-middle", "-partly-start"])
        #expect(Self.looks(closed, TrailLook.near) == ["-closed"])
        #expect(Self.looks(try Self.line(.noClosureListed, mayBePrivate: true), TrailLook.near) == ["-dots"])
        let both = try Self.line(.partlyClosed, mayBePrivate: true)
        #expect(Self.looks(both, TrailLook.near) == ["-partly", "-partly-middle", "-partly-start"])
        // One line for MapLibre each, so none takes the look of another.
        #expect(TrailLine.alike([none, somewhere, closed, none]).count == 3)
    }

    /// All trails were gone for a moment each time the map went over the zoom where the lines get their dashes: until the new
    /// tiles are made it shows those of the level before, and they had only the other kind of lines.
    @Test func whereTheLinesChangeTheTilesOfBothSidesHaveBoth() {
        /// As MapLibre decides which lines a tile has.
        func isIn(_ level: Int, _ span: TrailLook.Span) -> Bool {
            Double(level) >= span.inTiles.lowerBound.rounded(.down)
                && Double(level) < span.inTiles.upperBound.rounded(.up)
        }
        for level in [8, 9] { #expect(isIn(level, TrailLook.whole) && isIn(level, TrailLook.dashed)) }
        // From closer up the exact lines are there. On the way out the outlines have to be there again.
        #expect(isIn(11, TrailLook.dashed) && isIn(12, TrailLook.dashed))
        #expect(!isIn(7, TrailLook.dashed) && !isIn(10, TrailLook.whole))
        // And only one of them is ever to be seen: together the red of one would show between the green dashes of the other.
        func isSeen(_ zoom: Double, _ span: TrailLook.Span, isWaiting: Bool = false) -> Bool {
            span.inTiles.contains(zoom)
                && span.steps(isWaiting: isWaiting).filter { $0.key <= zoom }.max { $0.key < $1.key }?.value == 1
        }
        for zoom in [0, 4, 7.9, 8, 8.99] { #expect(isSeen(zoom, TrailLook.whole) && !isSeen(zoom, TrailLook.dashed)) }
        for zoom in [9, 9.5, 10, 11.99] { #expect(!isSeen(zoom, TrailLook.whole) && isSeen(zoom, TrailLook.dashed)) }
        for zoom in [12, 12.5, 15] { #expect(!isSeen(zoom, TrailLook.whole) && !isSeen(zoom, TrailLook.dashed)) }
        // Until the exact lines are there the outlines stay, and nothing else changes.
        for zoom in [9, 11.99, 12, 13.9] { #expect(isSeen(zoom, TrailLook.dashed, isWaiting: true)) }
        for zoom in [8.9, 14, 15] { #expect(!isSeen(zoom, TrailLook.dashed, isWaiting: true)) }
    }

    /// Red, green and red, in dashes of another length than the others have. As quiet as they are.
    @Test func itsPiecesFitAndAreNoHeavier() throws {
        let line = try Self.line(.partlyClosed)
        let looks = TrailLook.near.filter { NSPredicate(format: $0.rule).evaluate(with: line.attributes) }.map(\.line)
        #expect(Set(looks.map { $0.dash.reduce(0, +) }).count == 1)
        #expect(looks.allSatisfy { $0.width == MapLine.other.width })
        #expect(looks.map(\.edge) == [MapLine.other.edge, 0, 0])
        #expect(looks[0].dash != MapLine.other.dash && looks[0].dash != MapLine.otherClosed.dash)
        /// What one sees so far from where the line begins, points. The last one lies on top.
        func color(at place: Double) -> Shade? { looks.last { place < $0.dash[0] }?.color }
        let (red, green) = (MapLine.otherClosed.color, MapLine.other.color)
        #expect([1, 2, 4, 6, 13, 15, 16].map(color) == [red, red, green, green, green, red, red])
        #expect(color(at: 18) == nil)
    }

    /// The page has no closure listed then, and a big sign for a few steps at a junction would say otherwise.
    @Test func aFewStepsThatOnlyAnotherTrailSaysAreClosedHaveNoSign() {
        func part(_ metres: Double) -> [Coordinate] {
            [Coordinate(latitude: 45, longitude: -85), Coordinate(latitude: 45 + metres / 111_195, longitude: -85)]
        }
        var lines = Hike.Drawn()
        lines.closed = [part(9)]
        lines.closedByOthers = [part(9), part(29), part(31), part(400)]
        #expect(lines.signs == [part(9), part(31), part(400)])
    }
}

/// What a screen reads for one edition after the other.
@MainActor
struct LookupTests {
    @Test func whatIsNoLongerWantedTakesNoPlace() async {
        var shown: [String] = []
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let old = Task {
            await lookUp {
                // Reading goes on to its end, also when nobody waits for it any more.
                await Task.detached { for await _ in gate { return } }.value
                return "old"
            } then: {
                shown.append($0)
            }
        }
        await Task.yield()
        old.cancel()
        await lookUp {
            "new"
        } then: {
            shown.append($0)
        }
        open.yield()
        await old.value
        #expect(shown == ["new"])
    }
}

/// Files with the trails of one search after the other.
struct TrailLinesTests {
    private static func name(_ file: URL?) -> String? { file?.lastPathComponent }

    @Test func anOldBuildTakesNothingFromTheMap() throws {
        let folder = URL.temporaryDirectory.appending(path: "Lines-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = TrailLines(in: folder)
        func names() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }

        let all = try #require(files.file(nil, all: "all", turn: files.next()) { [] })
        files.use(all)
        // The first is still at work when the second one is asked for, made, and on the map.
        let first = files.next()
        var second: URL?
        #expect(
            files.file("first", all: "all", turn: first) {
                second = files.file("second", all: "all", turn: files.next()) { [] }
                return []
            } == nil)
        files.use(try #require(second))
        #expect(try names() == ["all", "second"])
        // One that only begins now, after a newer one, doesn't take anything away either.
        #expect(files.file("other", all: "all", turn: first) { [] } == nil)
        #expect(try names() == ["all", "second"])
        // The map may not have read it yet when the next one is made.
        let third = try #require(files.file("third", all: "all", turn: files.next()) { [] })
        #expect(try names() == ["all", "second", "third"])
        files.use(third)
        #expect(Self.name(files.file("fourth", all: "all", turn: files.next()) { [] }) == "fourth")
        #expect(try names() == ["all", "third", "fourth"])
        // The one in use is there right away.
        #expect(Self.name(files.file("third", all: "all", turn: files.next()) { [] }) == "third")
    }
}
