import SwiftUI
import TrailKit

/// A screen that says something and has a button for it. Both are in sight at once, with the button at the bottom edge, and
/// nothing is cut in half there: large text gets only as large as there is room. The rest begins below that.
struct FirstView<Words: View, Main: View, Rest: View>: View {
    /// What `rest` is.
    enum Below {
        /// More to read, for whoever wants to.
        case words
        /// The same, of which the top is in sight, as nobody scrolls to what they don't know of.
        case moreWords
        /// Another way to go on, with the top in sight. It looks like the first button.
        case button
    }

    var alignment = HorizontalAlignment.leading
    var below = Below.words
    /// There can be more to say than has room. Then it is as large as the hiker has set it, and the button comes after it.
    var scrolls = false
    @ViewBuilder var words: Words
    @ViewBuilder var button: Main
    @ViewBuilder var rest: Rest
    @Environment(\.screen) private var screen
    /// The one that had room, so that the buttons below have the same.
    @State private var look = FirstLook(size: .accessibility5)

    var body: some View {
        GeometryReader { space in
            let bottom = below == .words ? screen.firstBottom : Self.gap + Self.top
            let height = space.size.height + space.safeAreaInsets.bottom - bottom
            let side = screen.firstSide
            ScrollView {
                VStack(spacing: Self.gap) {
                    AtLeast(height: height) {
                        Fitting(chosen: $look, scrolls: scrolls) {
                            VStack(spacing: 0) {
                                VStack(alignment: alignment, spacing: 4) { words }
                                    .frame(
                                        maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top)
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 5)
                                button.padding(.horizontal, side)
                            }
                        }
                    }
                    if below == .button {
                        rest.dynamicTypeSize(...look.size).padding(.horizontal, side)
                    } else {
                        rest.environment(\.isBrief, look.isBrief).environment(\.nameLines, look.nameLines)
                    }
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

/// How the words of a first screen had room.
struct FirstLook {
    /// No text on it is larger.
    var size: DynamicTypeSize
    /// What matters less is left out there, and said below.
    var isBrief = false
    /// Even so the name is too long. It ends after so many lines there, and is said in full below.
    var nameLines: Int?
}

extension EnvironmentValues {
    @Entry var isBrief = false
    @Entry var nameLines: Int?
}

/// Its content has so much room, and gets more only when it needs that.
private struct AtLeast: Layout {
    let height: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size =
            subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: max(height, 0))) ?? .zero
        return CGSize(width: size.width, height: max(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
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
    var chosen: Binding<FirstLook> = .constant(FirstLook(size: .large))
    /// Where even normal text has no room it says less (`isBrief`), and then less of the name (`nameLines`). If that doesn't help it
    /// is as large as the hiker has set it, and goes on below.
    var scrolls = false
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    /// As it is set, and then what is smaller.
    private var sizes: [DynamicTypeSize] {
        [.accessibility5]
            + [.accessibility3, .accessibility2, .accessibility1, .xxxLarge, .xxLarge, .xLarge, .large]
            .filter { $0 < textSize }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(sizes, id: \.self) { size in
                // Only the one that is shown appears.
                content.dynamicTypeSize(...size).onAppear { chosen.wrappedValue = FirstLook(size: size) }
            }
            if scrolls {
                ForEach([nil, 3, 2], id: \.self) { lines in
                    content.dynamicTypeSize(...DynamicTypeSize.large)
                        .environment(\.isBrief, true).environment(\.nameLines, lines)
                        .onAppear { chosen.wrappedValue = FirstLook(size: .large, isBrief: true, nameLines: lines) }
                }
                content.onAppear { chosen.wrappedValue = FirstLook(size: .accessibility5) }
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
            Text(hike.hasNoTrail ? "We save where you walk" : "A tap when you leave the trail")
                .font(.own(.heavy, screen.between(15.5, 20), like: .title3)).tightLines()
                .accessibilityAddTraits(.isHeader)
            // The button to close it takes a lot of a small screen.
            Text("With the screen off too, by a workout in Apple Health.")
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
