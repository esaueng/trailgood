import SwiftUI

/// The dark side of every color: the watch is always dark.
extension ShapeStyle where Self == Color {
    static var lake: Color { Color(hex: Shade.lake.dark) }
    static var onLake: Color { Color(hex: Shade.onLake.dark) }
    static var go: Color { Color(hex: Shade.go.dark) }
    static var stop: Color { Color(hex: Shade.stop.dark) }
    static var stopGround: Color { Color(hex: Shade.stopGround.dark) }
    static var care: Color { Color(hex: Shade.care.dark) }
    static var careGround: Color { Color(hex: Shade.careGround.dark) }
    static var amber: Color { Color(hex: Shade.amber.dark) }
    static var ink: Color { Color(hex: Shade.ink.dark) }
    static var soft: Color { Color(hex: Shade.soft.dark) }
    static var mist: Color { Color(hex: Shade.mist.dark) }
}

/// The sizes of DESIGN.md for the watch. They all grow with the text size the hiker has set.
extension Font {
    /// What is happening now, and the name of a hike.
    static let now = Font.custom("NationalPark-ExtraBold", size: 23, relativeTo: .title3)
    /// The number that matters now.
    static let figure = Font.custom("NationalPark-ExtraBold", size: 36, relativeTo: .title)
    static let line = Font.custom("NationalPark-SemiBold", size: 15, relativeTo: .body)
    static let button = Font.custom("NationalPark-Bold", size: 20, relativeTo: .title3)
    static let heading = Font.custom("NationalPark-Bold", size: 17, relativeTo: .headline)
    static let words = Font.caption

    /// Our own type in a size that depends on the watch. It grows with the text size like the others.
    static func own(_ weight: OwnWeight, _ size: Double, like style: Font.TextStyle = .body) -> Font {
        .custom("NationalPark-\(weight.rawValue)", size: size, relativeTo: style)
    }
    enum OwnWeight: String { case semibold = "SemiBold", bold = "Bold", heavy = "ExtraBold" }
}

extension View {
    /// Lines close to each other, for names and titles.
    func tightLines() -> some View { lineHeight(.tight).textRenderer(WholeLetters()) }
}

/// Draws text as it is, with room around it. Without that watchOS 26 cuts off what hangs below the last of several tight lines
/// in a list, such as the tail of a "p".
private struct WholeLetters: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

extension DynamicTypeSize {
    /// Of `steps`, the largest first and down to `least`, the sizes that differ where this one is set. A limit above that
    /// changes nothing, but `ViewThatFits` makes and lays out every view it is given. So two of the same size take the time
    /// of both.
    func different(_ steps: [DynamicTypeSize], least: DynamicTypeSize = .xSmall) -> [DynamicTypeSize] {
        steps.filter { $0 >= least }.map { min($0, self) }.once
    }
}

extension Sequence where Element: Hashable {
    /// Each of them where it is first.
    var once: [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

/// A few words on one line, in the largest size that has room there, up to the one the hiker has set. Only where even the
/// `least` is too wide they take several lines, in the size that was set. Around several buttons it gives all of them the
/// same size.
///
/// In a list that is too slow. What a row says knows its size before it is laid out: `WordWidth`.
struct OneLine<Words: View>: View {
    /// Two lines in a large size are read better than one in a smaller one than this.
    var least = DynamicTypeSize.large
    @ViewBuilder var words: Words
    @Environment(\.dynamicTypeSize) private var textSize
    #if DEBUG
        @Environment(\.tally) private var tally
    #endif

    static var sizes: [DynamicTypeSize] {
        [.accessibility5, .accessibility3, .accessibility1, .xxxLarge, .xLarge, .large, .small, .xSmall]
    }

    var body: some View {
        #if DEBUG
            let _ = tally?.count(.tries)
        #endif
        ViewThatFits(in: .horizontal) {
            ForEach(textSize.different(Self.sizes, least: least), id: \.self) { size in
                words.lineLimit(1).dynamicTypeSize(...size)
            }
            words
        }
    }
}

extension EnvironmentValues {
    /// How high the buttons are at least, unless one says that itself.
    @Entry var buttonHeight = 50.0
}

/// The main button of a screen, as wide as it.
struct MainButton: ButtonStyle {
    var color = Color.lake
    var words = Color.onLake
    /// How high it is at least.
    var height: Double?
    /// Smaller than this its words take several lines.
    var least = DynamicTypeSize.large
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.buttonHeight) private var usual
    /// As round as the screen.
    nonisolated static let corner = 25.0

    func makeBody(configuration: Configuration) -> some View {
        OneLine(least: least) { configuration.label }
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: height ?? usual)
            .foregroundStyle(words)
            .background(color, in: .rect(cornerRadius: Self.corner))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.5)
    }
}

struct OutlineButton: ButtonStyle {
    var color = Color.ink
    /// The same as of the main button next to it.
    var height: Double?
    @Environment(\.buttonHeight) private var usual

    func makeBody(configuration: Configuration) -> some View {
        OneLine { configuration.label }
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: height ?? usual)
            .foregroundStyle(color)
            .overlay { RoundedRectangle(cornerRadius: MainButton.corner).strokeBorder(color, lineWidth: 2) }
            .contentShape(.rect(cornerRadius: MainButton.corner))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == MainButton {
    static var main: MainButton { MainButton() }
}

extension ButtonStyle where Self == OutlineButton {
    static var outline: OutlineButton { OutlineButton() }
}

/// Something to know first, with its buttons. All of them are in sight at once, with the last one at the bottom edge. Only what
/// is too long for that scrolls.
struct QuestionView<Buttons: View>: View {
    let question: StartQuestion
    @ViewBuilder var buttons: Buttons
    @Environment(\.screen) private var screen

    var body: some View {
        FirstView(scrolls: true) {
            Name(question.title).font(.own(.heavy, screen.between(19, 23), like: .title3)).tightLines()
                .accessibilityAddTraits(.isHeader)
            ForEach(question.texts, id: \.self) { Text($0).font(.words) }
        } button: {
            Together { buttons }
        } rest: {
        }
    }

    /// The buttons over each other, a little lower where there is hardly room.
    private struct Together<Content: View>: View {
        @ViewBuilder var content: Content
        @Environment(\.screen) private var screen
        @Environment(\.isBrief) private var isBrief

        var body: some View {
            OneLine { VStack(spacing: isBrief ? 4 : screen.between(5, 7)) { content } }
                .environment(\.buttonHeight, isBrief ? 36 : screen.between(40, 48))
        }
    }
}
