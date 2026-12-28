import SwiftUI
import TrailKit

/// What is happening now, over the map: a small sign while all is well, and a large band when it matters.
struct HikeBand: View {
    let session: HikeSession
    let tops: FrameView.Tops
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var kept = Kept<Says>()
    @State private var clock = Clock()

    private struct Says: Equatable {
        var band: BandText
        var small: SmallSign?

        @MainActor init(_ session: HikeSession) {
            let guidance = session.guidance
            if let issue = session.issue, !session.recording.isPaused {
                band = BandText(issue)
            } else {
                band = BandText(guidance, session.estimate)
                small = SmallSign(guidance, band)
            }
        }
    }

    var body: some View {
        let says = kept.value(isSeen: phase != .background) { Says(session) }
        let frame = model.frame
        ZStack(alignment: .topLeading) {
            // Whatever goes is gone at once: two of them would say two things.
            if let small = says.small {
                // With only the numbers on the screen it stays while it leads back.
                if !frame.isPutAway || small.leads {
                    SmallBand(sign: small, line: says.band.line)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { tell(tops.status + 4 + $0, false) }
                        .padding(.top, tops.status + 4).padding(.horizontal, 12)
                        .transition(.asymmetric(insertion: arrival(small: true), removal: .identity))
                }
            } else {
                AtMost(height: room) {
                    LargeBand(text: says.band, isSmall: tops.screen < 700, status: tops.status)
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { tell($0, true) }
                .transition(.asymmetric(insertion: arrival(small: false), removal: .identity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.36), value: says.small == nil)
        .onChange(of: says.band.title) {
            // A warning brings back what the hiker has put away.
            if says.small == nil { frame.isPutAway = false }
            AccessibilityNotification.Announcement("\(says.band.title). \(says.band.line ?? "")").post()
        }
        .onChange(of: says.small == nil ? says.band.tone : nil, initial: true) { _, tone in clock.use(tone) }
        .onDisappear { clock.use(nil) }
    }

    /// What is happening now and the buttons are never cut, so the words can only scroll when both need the whole screen.
    private var room: Double { max(tops.screen - model.frame.lowDock - 110, 200) }

    private func tell(_ bottom: Double, _ isLarge: Bool) {
        // A large text takes the width of the compass too.
        model.frame.band = Frame.Band(bottom: bottom, isWide: isLarge || textSize.isAccessibilitySize)
    }

    private func arrival(small: Bool) -> AnyTransition {
        reduceMotion ? .opacity : small ? .scale(scale: 1.12).combined(with: .opacity) : .move(edge: .top)
    }
}

/// Keeps what a screen shows of a hike while nobody can see it. With the screen off the hike goes on for hours, and none of it
/// has to be worked out or drawn: nothing is read from it then, so nothing here is asked again either.
@MainActor
final class Kept<Value> {
    private var last: Value?

    func value(isSeen: Bool, _ new: () -> Value) -> Value {
        if !isSeen, let last { return last }
        let value = new()
        last = value
        return value
    }
}

private struct SmallBand: View {
    let sign: SmallSign
    /// Everything there is to say, for VoiceOver.
    let line: String?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isHigh = sign.isHigh || textSize.isAccessibilitySize
        let words =
            isHigh
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 9))
        HStack(spacing: isHigh ? 11 : 8) {
            if let sign = sign.sign {
                sign.image.frame(width: isHigh ? 26 : 20, height: isHigh ? 26 : 20)
                    .rotationEffect(.degrees(self.sign.turn))
            }
            words {
                Text(sign.title).font(.sign).accessibilityAddTraits(.isHeader).accessibilityIdentifier("status")
                    .accessibilityValue(sign.text == nil ? line ?? "" : "")
                if let text = sign.text {
                    Text(text).font(.signLine).monospacedDigit().accessibilityLabel(line ?? text)
                        .accessibilityIdentifier("status-line")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(BandText.Tone.green.words)
        .padding(.leading, 11).padding(.trailing, 15).padding(.vertical, isHigh ? 7 : 4)
        .frame(minHeight: isHigh ? 56 : 40)
        .background(BandText.Tone.green.ground, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.27), radius: 2.5, y: 1)
        // The compass is next to it.
        .padding(.trailing, textSize.isAccessibilitySize ? 0 : 60)
        .allowsHitTesting(false)
    }
}

/// Across the top, over the status bar, to be read at a glance.
private struct LargeBand: View {
    let text: BandText
    /// On a small iPhone.
    let isSmall: Bool
    let status: Double
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // A direction must never be cut short, so it scrolls before it is.
        ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
        }
        .padding(.top, status)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(text.tone.words)
        .background {
            UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26).fill(text.tone.ground)
                .shadow(color: .black.opacity(0.2), radius: 9, y: 4)
        }
    }

    private var words: some View {
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        let size = isSmall ? 52.0 : 60
        return layout {
            if let sign = text.sign {
                sign.image.frame(width: size, height: size).rotationEffect(.degrees(text.turn))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title).font(.now).accessibilityAddTraits(.isHeader).accessibilityIdentifier("status")
                    .fixedSize(horizontal: false, vertical: true)
                if let line = text.line {
                    Text(line).font(.line).accessibilityIdentifier("status-line")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // Each text needs to be told so itself.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, isSmall ? 12 : 18)
    }
}

/// As high as what is in it, up to a height.
private struct AtMost: Layout {
    let height: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// iOS draws the clock in black or white, by the colors of the whole app. On the band it has to be what the band's words are,
/// and only a window can say so. This one lets every touch through and shows nothing.
@MainActor
private final class Clock {
    private final class Screen: UIViewController {
        var style = UIStatusBarStyle.default { didSet { setNeedsStatusBarAppearanceUpdate() } }
        override var preferredStatusBarStyle: UIStatusBarStyle { style }
    }

    private final class Glass: UIWindow {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }

    private var window: Glass?

    /// - Parameter tone: Of the band, or nil when there is none.
    func use(_ tone: BandText.Tone?) {
        guard let tone else {
            window?.isHidden = true
            return window = nil
        }
        if window == nil,
            let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first
        {
            let glass = Glass(windowScene: scene)
            let screen = Screen()
            screen.view.backgroundColor = .clear
            screen.view.accessibilityElementsHidden = true
            (glass.rootViewController, glass.backgroundColor, glass.isUserInteractionEnabled) = (screen, .clear, false)
            glass.isHidden = false
            window = glass
        }
        (window?.rootViewController as? Screen)?.style = tone == .amber ? .darkContent : .lightContent
    }
}
