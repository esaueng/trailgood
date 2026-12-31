import CoreText
import SwiftUI

/// How wide words are on one line, from their letters alone.
///
/// `ViewThatFits` finds the size that has room by making a view of each size and laying it out. On watchOS 26 a row of a list took ten
/// times as long with that as without, and the list stood still while one came in sight. This takes next to nothing, so a row picks the
/// size of its words first and then makes only those.
@MainActor
struct WordWidth {
    let font: Font
    /// Whether the hiker has set bold text.
    let legibility: LegibilityWeight?

    private struct Key: Hashable {
        let font: Font
        let size: DynamicTypeSize
        let legibility: LegibilityWeight?
    }
    /// The same as SwiftUI takes. A few for each text size.
    private static var fonts: [Key: CTFont] = [:]

    private func letters(at size: DynamicTypeSize) -> CTFont {
        let key = Key(font: font, size: size, legibility: legibility)
        if let known = Self.fonts[key] { return known }
        var values = EnvironmentValues()
        (values.dynamicTypeSize, values.legibilityWeight) = (size, legibility)
        let letters = font.resolve(in: values.fontResolutionContext).ctFont
        Self.fonts[key] = letters
        return letters
    }

    /// Up to the next half point, as a text is laid out.
    func of(_ words: some StringProtocol, at size: DynamicTypeSize) -> Double {
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: String(words), attributes: [.init(kCTFontAttributeName as String): letters(at: size)]))
        return (CTLineGetTypographicBounds(line, nil, nil, nil) * 2).rounded(.up) / 2
    }

    /// The first of `sizes` at which each of `lines` has room.
    /// - Parameter beside: What is next to them, at a size.
    func first(
        of sizes: [DynamicTypeSize], where lines: [some StringProtocol], fit room: Double,
        beside: (DynamicTypeSize) -> Double = { _ in 0 }
    ) -> DynamicTypeSize? {
        sizes.first { size in
            let left = room - beside(size)
            return lines.allSatisfy { of($0, at: size) <= left }
        }
    }

    /// What `ScaledMetric` makes of a measure.
    static func scaled(_ measure: Double, at size: DynamicTypeSize) -> Double {
        let letters = WordWidth(font: .custom("NationalPark-Bold", size: measure, relativeTo: .body), legibility: nil)
        return CTFontGetSize(letters.letters(at: size))
    }
}

extension EnvironmentValues {
    /// How wide words can be here. Nil where nobody says so: then they are laid out to find out what has room.
    @Entry var room: Double?
}

/// How wide a row of a list is inside.
///
/// watchOS only tells once it lays one out, and by then its words are made. So this begins with what was measured for each size of the
/// watch, and the first row that turns out to be of another width corrects it for all.
@MainActor @Observable
final class RowRoom {
    static let ofTheApp = RowRoom()
    /// By the width of the screen.
    private var found: [Double: Double] = [:]

    func inside(_ screen: WatchScreen) -> Double { found[screen.width] ?? screen.rowInside }

    func check(_ width: Double, on screen: WatchScreen) {
        if width > 0, abs(width - inside(screen)) > 0.1 { found[screen.width] = width }
    }
}

extension View {
    /// A row of a list, as wide as there is room. A word in it that reaches over the edge makes it no wider, for itself or for others.
    func asRow(on screen: WatchScreen) -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Double.self) {
                $0.size.width
            } action: {
                RowRoom.ofTheApp.check($0, on: screen)
            }
    }
}
