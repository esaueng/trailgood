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
        #expect(Self.looks(somewhere, TrailLook.near) == ["-partly", "-partly-rest"])
        #expect(Self.looks(closed, TrailLook.near) == ["-closed"])
        #expect(Self.looks(try Self.line(.noClosureListed, mayBePrivate: true), TrailLook.near) == ["-dots"])
        let both = try Self.line(.partlyClosed, mayBePrivate: true)
        #expect(Self.looks(both, TrailLook.near) == ["-partly", "-partly-rest"])
        // One line for MapLibre each, so none takes the look of another.
        #expect(TrailLine.alike([none, somewhere, closed, none]).count == 3)
    }

    /// Red and green by turns, in dashes of another length than the others have. As quiet as they are.
    @Test func itsPiecesFitAndAreNoHeavier() {
        let (dash, rest, other) = (MapLine.otherPartlyClosed, MapLine.otherPartlyClosedRest, MapLine.other)
        #expect(dash.dash.reduce(0, +) == rest.dash.reduce(0, +) && rest.dash[0] < dash.dash[0])
        #expect(dash.color == MapLine.otherClosed.color && rest.color == other.color)
        #expect(dash.width == other.width && rest.width == other.width && dash.edge == other.edge)
        #expect(dash.dash != other.dash && dash.dash != MapLine.otherClosed.dash)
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
