import CoreGraphics
import SwiftUI
import Testing
import TrailKit

@testable import TrailGoodWatch

/// The rows of the lists. They know the size of their words before anything is laid out, and that has to be the size that has room.
@MainActor
struct RowTests {
    private nonisolated static let sizes: [DynamicTypeSize] = [
        .xSmall, .small, .large, .xLarge, .xxxLarge, .accessibility1, .accessibility5,
    ]

    private static func all() async throws -> [Hike] { try await Library.inTheApp().open(isHiking: false).hikes }

    private func laidOut(_ view: some View, at size: DynamicTypeSize, _ weight: LegibilityWeight?) -> Double {
        var width = 0.0
        let renderer = ImageRenderer(
            content: view.lineLimit(1).fixedSize().dynamicTypeSize(size).environment(\.legibilityWeight, weight))
        // As every watch.
        renderer.scale = 2
        renderer.render { size, _ in width = size.width }
        return width
    }

    /// Too narrow would cut a name off, and too wide make it smaller than it has to be.
    @Test(arguments: sizes) func wordsAreAsWideAsTheyAreLaidOut(size: DynamicTypeSize) async throws {
        let names = Set(try await Self.all().flatMap { [$0.name, $0.place] }).sorted()
        let some = stride(from: Self.sizes.firstIndex(of: size) ?? 0, to: names.count, by: 9).map { names[$0] }
        #expect(some.count > 300)
        for weight in [LegibilityWeight.regular, .bold] {
            func check(_ words: String, _ font: Font, isBold: Bool = false) {
                let text = Text(words).fontWeight(isBold ? .bold : nil).font(font).tightLines()
                let wide = laidOut(text, at: size, weight)
                let said = WordWidth(font: isBold ? font.weight(.bold) : font, legibility: weight).of(words, at: size)
                #expect(abs(wide - said) < 0.01, "\(words): \(wide), not \(said)")
            }
            for name in some { check(name, .heading) }
            for text in ["~50 min · 1.7 mi", "~1¾ h · 3.6 mi", "11.6 mi of trails", "~1¾\u{00A0}h", "0.4 mi one way"] {
                check(text, .words)
            }
            for text in ["Partly closed", "Rerouted", "Closures unknown", "Closed part nearby"] {
                check(text, .words, isBold: true)
            }
        }
        struct Square: View {
            @ScaledMetric var side = 18.0
            var body: some View { Color.red.frame(width: side, height: side) }
        }
        #expect(abs(laidOut(Square(), at: size, nil) - WordWidth.scaled(18, at: size)) < 0.51)
    }

    private static let screens = [(162.0, 197.0), (187, 223), (205, 251)].map {
        WatchScreen(size: CGSize(width: $0.0, height: $0.1))
    }

    /// Those with the longest names and words, and some of everything that a row can say.
    private static func some() async throws -> [Hike] {
        let all = try await all()
        func word(_ hike: Hike) -> Int { hike.name.split(separator: " ").map(\.count).max() ?? 0 }
        let states: [Hike.Access.Status] = [.closed, .partlyClosed, .rerouted, .unknown]
        return all.sorted { $0.name.count > $1.name.count }.prefix(8) + all.sorted { word($0) > word($1) }.prefix(8)
            + states.flatMap { status in all.filter { $0.access.status == status }.prefix(3) }
            + all.filter { $0.mayBePrivate != nil }.prefix(3) + stride(from: 0, to: all.count, by: 211).map { all[$0] }
    }

    private func picture(_ view: some View, _ size: DynamicTypeSize, _ width: Double) throws -> CFData? {
        let renderer = ImageRenderer(
            content: view.environment(\.dynamicTypeSize, size).environment(\.colorScheme, .dark).frame(width: width))
        renderer.scale = 2
        return try #require(renderer.cgImage).dataProvider?.data
    }

    /// Known before, the size is the one that trying finds. The words are the same to the last dot.
    @Test(arguments: sizes) func theSizeIsTheOneThatTryingFinds(size: DynamicTypeSize) async throws {
        for hike in try await Self.some() {
            let name = Name(hike.name).font(.heading).tightLines()
            // Where it has no room in any size it goes on after these.
            let mayGoOn = hike.name.contains { "-/".contains($0) }
            for width in [99.0, 119, 130, 143, 174] {
                let known = try picture(name.environment(\.room, width), size, width)
                if try known != picture(name, size, width) {
                    #expect(mayGoOn, "\(hike.name) in \(width)")
                }
            }
            guard NoticeText(hike).brief != nil else { continue }
            let flag = NoticeFlag(notice: NoticeText(hike)).font(.words)
            for width in [80.0, 143, 174] {
                #expect(
                    try picture(flag.environment(\.room, width), size, width) == picture(flag, size, width),
                    "\(NoticeText(hike).brief ?? "") in \(width)")
            }
        }
    }

    /// How wide and high it gets where there is so much room.
    private func size(of view: some View, in width: Double, at size: DynamicTypeSize) -> CGSize {
        var found = CGSize.zero
        let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size))
        (renderer.scale, renderer.proposedSize) = (2, ProposedViewSize(width: width, height: nil))
        renderer.render { size, _ in found = size }
        return found
    }

    /// "Millersville" has more letters than "Meadowbrook", and is a quarter narrower.
    @Test func theWidestWordHasRoomNotOnlyTheLongest() throws {
        for (name, longest, widest) in [
            ("Millersville Meadowbrook Loop", "Millersville", "Meadowbrook"),
            ("The Hillcrest Mammoth Trail", "Hillcrest", "Mammoth"), ("Illinois Wyoming Path", "Illinois", "Wyoming"),
        ] {
            let width = WordWidth(font: .heading, legibility: nil)
            // Of the usual size only the longest has room, and of the next one both.
            let room = (width.of(widest, at: .small) + width.of(widest, at: .large)) / 2
            #expect(longest.count > widest.count && width.of(longest, at: .large) < room, "\(name)")
            #expect(width.of(widest, at: .small) < room && room < width.of(widest, at: .large), "\(name)")
            let right = Text(name).font(.heading).tightLines().fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).dynamicTypeSize(...DynamicTypeSize.small)
            let row = Name(name).font(.heading).tightLines()
            #expect(try picture(row.environment(\.room, room), .large, room) == picture(right, .large, room), "\(name)")
            #expect(try picture(row, .large, room) == picture(right, .large, room), "\(name), tried")
        }
    }

    /// Where even the smallest letters have no room on a line.
    @Test func noNameIsBrokenInAWordOrCutOff() async throws {
        let room = 80.0
        func view(_ name: String) -> some View { Name(name).font(.heading).tightLines().environment(\.room, room) }
        // Rather over the edge than in two.
        for (name, word) in [
            ("Independence Oaks County Park", "Independence"), ("The Conservation Area Trail", "Conservation"),
        ] {
            let wide = WordWidth(font: .heading, legibility: nil).of(word, at: .xSmall)
            #expect(wide > room && abs(size(of: view(name), in: room, at: .large).width - wide) < 0.01, "\(name)")
        }
        // Not over it where the line may end within what has no space.
        for name in ["Boardman/Ottaway River Trail", "Gilcher-Crissman Park trails"] {
            let found = size(of: view(name), in: room, at: .large)
            #expect(found.width <= room, "\(name): \(found)")
        }
    }

    /// A list makes its rows while it moves. Each size that is tried there is made and laid out like a row of its own.
    @Test(arguments: sizes) func noRowTriesSizes(size: DynamicTypeSize) async throws {
        let model = try #require(ActionButton.model)
        let hikes = try await Self.some()
        let tally = ListTally()
        for screen in Self.screens {
            for hike in hikes {
                let row = HikeRow(hike: hike, away: 12_345, edition: 1).environment(model).environment(\.screen, screen)
                _ = try picture(row.environment(\.tally, tally), size, screen.rowInside)
                let count = CountRow(name: hike.place, count: 1234).environment(\.screen, screen)
                _ = try picture(count.environment(\.tally, tally), size, screen.rowInside)
            }
            #expect(tally.take()[.tries] == nil, "\(screen.width)")
        }
        // It does count.
        _ = try picture(OneLine { Text("Closed") }.environment(\.tally, tally), size, 100)
        #expect(tally.take()[.tries] != nil)
    }

    /// Of a watch that nobody has measured yet.
    @Test func theFirstRowSaysHowWideAllAre() {
        let (room, screen) = (RowRoom(), Self.screens[0])
        #expect(room.inside(screen) == screen.rowInside)
        room.check(0, on: screen)
        room.check(screen.rowInside + 0.05, on: screen)
        #expect(room.inside(screen) == screen.rowInside)
        room.check(151, on: screen)
        #expect(room.inside(screen) == 151)
    }

    /// Else all the others would take it for theirs, and be cut off.
    @Test(arguments: sizes) func aWordOverTheEdgeMakesNoRowWider(size: DynamicTypeSize) throws {
        for screen in Self.screens {
            for name in ["Independence Oaks County Park", "Conservationindependence Park"] {
                let row = CountRow(name: name, count: 123_456).environment(\.screen, screen)
                _ = try picture(row, size, screen.rowInside)
                #expect(RowRoom.ofTheApp.inside(screen) == screen.rowInside, "\(name) on \(screen.width)")
            }
        }
        // And one of another width is found.
        let screen = WatchScreen(size: CGSize(width: 999, height: 999))
        _ = try picture(CountRow(name: "Park", count: 1).environment(\.screen, screen), size, 700)
        #expect(RowRoom.ofTheApp.inside(screen) == 700)
    }

    // MARK: Sizes that are tried

    private final class Made { var count = 0 }
    private struct Counted: View {
        let made: Made
        var body: some View {
            let _ = made.count += 1
            Text("Partly closed").font(.words)
        }
    }

    /// What is larger than the set size looks like it, so each of those would be laid out for nothing.
    @Test(arguments: sizes) func onlySizesThatDifferAreTried(size: DynamicTypeSize) throws {
        let steps = OneLine<Text>.sizes
        let different = size.different(steps)
        #expect(different.first == size && Set(different).count == different.count)
        #expect(Set(different) == Set(steps.map { min($0, size) }))
        #expect(size.different([.accessibility1, .large]).allSatisfy { $0 <= .accessibility1 })
        let (line, page) = (Made(), Made())
        _ = try picture(OneLine(least: .xSmall) { Counted(made: line) }, size, 143)
        // And once without a limit, for what has no room in any.
        #expect(line.count <= different.count + 1)
        _ = try picture(Fitting { Counted(made: page) }.frame(height: 100), size, 143)
        #expect(page.count <= max(DynamicTypeSize.allCases.filter { $0 >= .large && $0 <= size }.count, 1))
        let limits = FaceWords<EmptyView>.Limits.all(at: size)
        #expect(Set(limits).count == limits.count && limits.allSatisfy { $0.large <= size && $0.small <= size })
    }
}
