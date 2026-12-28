import SwiftUI

extension UIColor {
    static let lake = of(.lake)
    static let onLake = of(.onLake)
    static let go = of(.go)
    /// Words on Go.
    static let onGo = UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? 0x06281A : 0xFFFFFF) }
    static let stop = of(.stop)
    static let stopGround = of(.stopGround)
    static let care = of(.care)
    static let careGround = of(.careGround)
    static let you = of(.you)
    static let ink = of(.ink)
    static let soft = of(.soft)
    static let paper = of(.paper)
    static let mist = of(.mist)
    static let rain = of(.rain)
    static let rule = of(.rule)

    convenience init(hex: Int) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
            alpha: 1)
    }

    static func of(_ shade: Shade) -> UIColor {
        UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? shade.dark : shade.light) }
    }

    /// One side of a pair, for maps, which don't change by themselves.
    func side(dark: Bool) -> UIColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
    }
}

extension Shade {
    /// For maps, which don't change by themselves.
    func side(dark isDark: Bool) -> UIColor { UIColor(hex: isDark ? dark : light) }
}

extension ShapeStyle where Self == Color {
    static var lake: Color { Color(uiColor: .lake) }
    static var onLake: Color { Color(uiColor: .onLake) }
    static var go: Color { Color(uiColor: .go) }
    static var stop: Color { Color(uiColor: .stop) }
    static var stopGround: Color { Color(uiColor: .stopGround) }
    static var care: Color { Color(uiColor: .care) }
    static var careGround: Color { Color(uiColor: .careGround) }
    static var ink: Color { Color(uiColor: .ink) }
    static var soft: Color { Color(uiColor: .soft) }
    static var paper: Color { Color(uiColor: .paper) }
    static var mist: Color { Color(uiColor: .mist) }
    static var rain: Color { Color(uiColor: .rain) }
    static var rule: Color { Color(uiColor: .rule) }
}

/// The sizes of DESIGN.md. They all grow with the text size the hiker has set.
extension Font {
    /// The name of a hike or screen.
    static let name = Font.custom("NationalPark-ExtraBold", size: 31, relativeTo: .largeTitle)
    /// The name of a screen on the sheet.
    static let pageName = Font.custom("NationalPark-ExtraBold", size: 27, relativeTo: .title)
    /// The number that matters now.
    static let figure = Font.custom("NationalPark-ExtraBold", size: 28, relativeTo: .title)
    static let smallFigure = Font.custom("NationalPark-ExtraBold", size: 24, relativeTo: .title2)
    static let button = Font.custom("NationalPark-Bold", size: 20, relativeTo: .title3)
    /// What is happening now, during a hike, and the line under it.
    static let now = Font.custom("NationalPark-ExtraBold", size: 34, relativeTo: .largeTitle)
    static let line = Font.custom("NationalPark-SemiBold", size: 20, relativeTo: .title3)
    /// Headings, and names in lists.
    static let heading = Font.custom("NationalPark-Bold", size: 19, relativeTo: .headline)
}

/// The one main button of a screen.
struct MainButton: ButtonStyle {
    /// It says what the app is doing, such as "Finding you". That is there to be read, so it isn't dimmed.
    var isBusy = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 64)
            .foregroundStyle(isBusy ? Color.ink : .onLake)
            .background(isBusy ? Color.mist : .lake, in: .rect(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.8 : isEnabled || isBusy ? 1 : 0.5)
    }
}

/// A second button that has to be seen, with an outline.
struct OutlineButton: ButtonStyle {
    var color = Color.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.button).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 64)
            .foregroundStyle(color)
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(color, lineWidth: 2) }
            .contentShape(.rect(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A button that is only words.
struct QuietButton: ButtonStyle {
    var color = Color.lake

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.button).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(color)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == MainButton {
    static var main: MainButton { MainButton() }
}

extension ButtonStyle where Self == QuietButton {
    static var quiet: QuietButton { QuietButton() }
}

extension ButtonStyle where Self == OutlineButton {
    static var outline: OutlineButton { OutlineButton() }
}

/// Words in a page that can be tapped. They set their own color, and unlike `.plain` this never dims them.
struct WordsButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The one button on a map.
struct OnMapButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.heading).foregroundStyle(.ink)
            .padding(.horizontal, 17).frame(minHeight: 50)
            .background(.paper, in: .capsule)
            .overlay { Capsule().strokeBorder(.rule) }
            .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The buttons at the bottom of a screen, within reach of a thumb.
struct Dock<Buttons: View>: View {
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 6) { buttons }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(.paper)
            .overlay(alignment: .top) { Rectangle().fill(.rule).frame(height: 1) }
    }
}

/// The main button and another one next to it, or under it where the words don't fit.
struct SideBySide<Main: View, Other: View>: View {
    @ViewBuilder var main: Main
    @ViewBuilder var other: Other
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            main
            other
        } else {
            HStack(spacing: 10) {
                main
                other.fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// A number and what it is, such as "2.5 mi" and "loop".
struct Figure: View {
    let value: String
    let name: String
    /// "Not known" is smaller than a number, so that three of them fit.
    var isKnown = true
    @Environment(\.isFigureWhole) private var isWhole
    @Environment(\.isFigureSmall) private var isSmall

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(!isKnown ? .heading : isSmall ? .smallFigure : .figure).foregroundStyle(.ink)
                .fixedSize(horizontal: isWhole, vertical: false)
            // Its words go on several lines, and take no more room than the number.
            if isWhole { words.frame(idealWidth: 0, alignment: .leading) } else { words }
        }
        .accessibilityElement(children: .combine)
    }

    private var words: some View { Text(name).font(.subheadline).foregroundStyle(.soft) }
}

extension EnvironmentValues {
    /// The number stays on one line, and the row has to be wide enough for it.
    @Entry var isFigureWhole = false
    /// Next to a close button there is less room.
    @Entry var isFigureSmall = false
}

/// Numbers next to each other, or below each other where they don't fit.
struct Figures<Content: View>: View {
    @ViewBuilder var figures: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) { figures }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 12) { figures }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Every screen with a map says whose it is.
struct MapCredit: View {
    var body: some View {
        Text("© OpenStreetMap contributors")
            .font(.system(size: 11)).foregroundStyle(.soft)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.paper, in: .rect(cornerRadius: 5))
            .padding(6)
            .allowsHitTesting(false)
    }
}

/// Lets the clock be read on a map.
struct UnderClock: View {
    let height: Double

    var body: some View {
        let land = Color(uiColor: MapLook.land)
        LinearGradient(
            colors: [land.opacity(0.9), land.opacity(0.75), land.opacity(0)], startPoint: .top, endPoint: .bottom
        )
        .frame(height: height + 12)
        .allowsHitTesting(false)
    }
}

/// A question, or something to know first, from the bottom of the screen. As high as its words.
struct AskSheet<Buttons: View>: View {
    let title: String
    let texts: [String]
    @ViewBuilder var buttons: Buttons
    @State private var height: CGFloat = 300

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.figure).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                ForEach(texts, id: \.self) { Text($0).foregroundStyle(.ink) }
                VStack(spacing: 8) { buttons }.padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.paper)
    }
}

extension AskSheet {
    init(_ question: StartQuestion, @ViewBuilder buttons: () -> Buttons) {
        self.init(title: question.title, texts: question.texts, buttons: buttons)
    }
}

/// One of several small steps, such as "Pause".
struct ChipButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout)).foregroundStyle(.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.soft, lineWidth: 1.5) }
            .contentShape(.rect(cornerRadius: 24))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Next to each other as far as there is room, and then on the next line.
struct Flow: Layout {
    var spacing: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(
            width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, in: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: .init(place.size))
        }
    }

    private func arrange(_ views: Subviews, in width: Double) -> [CGRect] {
        var (x, y, high) = (0.0, 0.0, 0.0)
        return views.map { view in
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, high) = (0, y + high + spacing, 0) }
            defer { (x, high) = (x + size.width + spacing, max(high, size.height)) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
