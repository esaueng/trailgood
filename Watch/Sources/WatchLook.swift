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

/// A few words on one line, in the largest size that has room there, up to the one the hiker has set. Only where even the
/// `least` is too wide they take several lines, in the size that was set. Around several buttons it gives all of them the
/// same size.
struct OneLine<Words: View>: View {
    /// Two lines in a large size are read better than one in a smaller one than this.
    var least = DynamicTypeSize.large
    @ViewBuilder var words: Words

    /// Most have the first or second, so few are ever measured.
    private static var sizes: [DynamicTypeSize] {
        [.accessibility5, .accessibility3, .accessibility1, .xxxLarge, .xLarge, .large, .small, .xSmall]
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Self.sizes.filter { $0 >= least }, id: \.self) { size in
                words.lineLimit(1).dynamicTypeSize(...size)
            }
            words
        }
    }
}

/// The main button of a screen, as wide as it.
struct MainButton: ButtonStyle {
    var color = Color.lake
    var words = Color.onLake
    /// How high it is at least.
    var height = 50.0
    /// Smaller than this its words take several lines.
    var least = DynamicTypeSize.large
    @Environment(\.isEnabled) private var isEnabled
    /// As round as the screen.
    nonisolated static let corner = 25.0

    func makeBody(configuration: Configuration) -> some View {
        OneLine(least: least) { configuration.label }
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(words)
            .background(color, in: .rect(cornerRadius: Self.corner))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.5)
    }
}

struct OutlineButton: ButtonStyle {
    var color = Color.ink
    /// The same as of the main button next to it.
    var height = 50.0

    func makeBody(configuration: Configuration) -> some View {
        OneLine { configuration.label }
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height)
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

/// Something to know first, with its buttons.
struct QuestionView<Buttons: View>: View {
    let question: StartQuestion
    @ViewBuilder var buttons: Buttons

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(question.title).font(.now).lineHeight(.tight).accessibilityAddTraits(.isHeader)
                ForEach(question.texts, id: \.self) { Text($0).font(.words) }
                OneLine { VStack(spacing: 8) { buttons } }.padding(.top, 2)
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }
}
