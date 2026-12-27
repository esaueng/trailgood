import SwiftUI

/// The colors of DESIGN.md, which says what each is for. Every one has a light and a dark side.
extension UIColor {
    static let lake = pair(0x0A4F57, 0x97DDDB)
    static let onLake = pair(0xFFFFFF, 0x08262B)
    static let go = pair(0x0F5233, 0x7BE0AB)
    static let stop = pair(0x941210, 0xFF9A90)
    static let stopGround = pair(0xFBE6E2, 0x431512)
    static let care = pair(0x6B4300, 0xFFD27A)
    static let careGround = pair(0xFDEECB, 0x3A2A08)
    static let you = pair(0x0A47A9, 0x7DB4FF)
    static let ink = pair(0x0F2226, 0xF1F6F4)
    static let soft = pair(0x3C5155, 0xBACACC)
    static let paper = pair(0xFFFFFF, 0x0B1B1F)
    static let mist = pair(0xE9F2F1, 0x172B30)
    static let rule = pair(0xCBD9D8, 0x33494F)

    convenience init(hex: Int) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
            alpha: 1)
    }

    static func pair(_ light: Int, _ dark: Int) -> UIColor {
        UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) }
    }

    /// One side of a pair, for maps, which don't change by themselves.
    func side(dark: Bool) -> UIColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
    }
}

extension ShapeStyle where Self == Color {
    static var lake: Color { Color(uiColor: .lake) }
    static var onLake: Color { Color(uiColor: .onLake) }
    static var stop: Color { Color(uiColor: .stop) }
    static var stopGround: Color { Color(uiColor: .stopGround) }
    static var care: Color { Color(uiColor: .care) }
    static var careGround: Color { Color(uiColor: .careGround) }
    static var ink: Color { Color(uiColor: .ink) }
    static var soft: Color { Color(uiColor: .soft) }
    static var paper: Color { Color(uiColor: .paper) }
    static var mist: Color { Color(uiColor: .mist) }
    static var rule: Color { Color(uiColor: .rule) }
}

/// The sizes of DESIGN.md. They all grow with the text size the hiker has set.
extension Font {
    /// The name of a hike or screen.
    static let name = Font.custom("NationalPark-ExtraBold", size: 31, relativeTo: .largeTitle)
    /// The number that matters now.
    static let figure = Font.custom("NationalPark-ExtraBold", size: 28, relativeTo: .title)
    static let button = Font.custom("NationalPark-Bold", size: 20, relativeTo: .title3)
    /// What is happening now, during a hike, and the line under it.
    static let now = Font.custom("NationalPark-ExtraBold", size: 34, relativeTo: .largeTitle)
    static let line = Font.custom("NationalPark-SemiBold", size: 20, relativeTo: .title3)
    /// Headings, and names in lists.
    static let heading = Font.custom("NationalPark-Bold", size: 19, relativeTo: .headline)
}

/// The app's own signs, one for each meaning. They are read out by the word next to them.
enum Sign: String {
    case arrow, tick, closed, paused, gps, gpsLost = "gps-lost"

    var image: Image { Image(decorative: rawValue).resizable() }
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

/// A number and what it is, such as "2.5 mi" and "loop".
struct Figure: View {
    let value: String
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.figure).foregroundStyle(.ink)
            Text(name).font(.subheadline).foregroundStyle(.soft)
        }
        .accessibilityElement(children: .combine)
    }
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
