import SwiftUI
import TrailKit

/// A screen that says something and has a button for it. Both are in sight at once, with the button at the bottom edge, and
/// nothing is cut in half there: large text gets only as large as there is room. The rest begins below that.
struct FirstView<Words: View, Main: View, Rest: View>: View {
    var alignment = HorizontalAlignment.leading
    /// `rest` is another way to go on. The top of it is in sight then, as nobody scrolls to what they don't know of.
    var showsRest = false
    @ViewBuilder var words: Words
    @ViewBuilder var button: Main
    @ViewBuilder var rest: Rest
    @Environment(\.screen) private var screen
    /// The one that had room, so that the buttons below have the same.
    @State private var size = DynamicTypeSize.accessibility5

    var body: some View {
        GeometryReader { space in
            let bottom = showsRest ? Self.gap + Self.top : screen.firstBottom
            let height = space.size.height + space.safeAreaInsets.bottom - bottom
            let side = screen.firstSide
            ScrollView {
                VStack(spacing: Self.gap) {
                    Fitting(chosen: $size) {
                        VStack(spacing: 0) {
                            VStack(alignment: alignment, spacing: 4) { words }
                                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 5)
                            button.padding(.horizontal, side)
                        }
                    }
                    .frame(height: height, alignment: .top)
                    rest.dynamicTypeSize(...size).padding(.horizontal, side)
                }
                .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(.ink)
    }

    private static var gap: Double { 7 }
    /// So much of `rest` is seen: its edge, and nothing of its words.
    private static var top: Double { 12 }
}

extension WatchScreen {
    /// How far the button of a `FirstView` is from the bottom, unless something shows below it.
    var firstBottom: Double { between(4, 8) }
    /// How much narrower it is than what there is to scroll. That is 6 points from the edge of the screen.
    var firstSide: Double { max(side(ofButtonAbove: firstBottom) - 6, 0) }
    /// How much room the words on it have.
    var firstRoom: Double { width - 2 * (6 + firstSide + 10) }

    /// How far from the edge a main button has to be, this far above the bottom, so that no round corner of the screen cuts
    /// into its own.
    func side(ofButtonAbove bottom: Double) -> Double {
        let (own, room) = (min(MainButton.corner, startHeight / 2), corner - min(MainButton.corner, startHeight / 2))
        let up = max(corner - bottom - own, 0)
        return up < room ? room - (room * room - up * up).squareRoot() : 0
    }
}

/// Its content as large as the hiker has set the text, or as there is room for in height. Never smaller than normal text.
struct Fitting<Content: View>: View {
    var chosen: Binding<DynamicTypeSize> = .constant(.large)
    @ViewBuilder var content: Content

    private static var sizes: [DynamicTypeSize] {
        [.accessibility5, .accessibility3, .accessibility2, .accessibility1, .xxxLarge, .xxLarge, .xLarge, .large]
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Self.sizes, id: \.self) { size in
                // Only the one that is shown appears.
                content.dynamicTypeSize(...size).onAppear { chosen.wrappedValue = size }
            }
        }
    }
}

/// What the first hike asks once, before Apple's own questions. Whoever doesn't want to closes it, as every sheet. What is
/// refused then doesn't keep the hike from starting.
struct PermissionQuestion: View {
    let hike: Hike
    let allow: () -> Void
    static let allows = "Allow and start"
    @Environment(\.screen) private var screen

    var body: some View {
        FirstView {
            Text(hike.hasNoTrail ? "We save where you walk" : "We tap your wrist when you leave the trail")
                .font(.own(.heavy, screen.between(15.5, 20), like: .title3)).lineHeight(.tight)
                .accessibilityAddTraits(.isHeader)
            // The button to close it takes a lot of a small screen.
            Text("With the screen off too. That needs a workout in Apple Health.")
                .font(screen.isSmall ? .footnote : .words)
        } button: {
            Button(action: allow) {
                OneLine(least: .xSmall) { Text(Self.allows) }
            }
            .buttonStyle(MainButton(height: screen.startHeight))
        } rest: {
        }
    }
}
