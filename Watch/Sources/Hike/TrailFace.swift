import SwiftUI
import TrailKit

/// Words that have the whole screen: a warning, a break, and the end of a hike. To be read in one glance.
struct TrailFace<Buttons: View>: View {
    let text: WristText
    /// Something that is wrong with the recording.
    var problems: [String] = []
    /// Around it, where the walk stays in sight.
    var ring: RingView.Shown?
    var mood = WalkLine.Piece.Kind.Mood.faded
    /// Only where the hiker has to choose.
    @ViewBuilder var buttons: Buttons
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ZStack {
            (isDimmed ? .black : text.tone.isLoud ? text.tone.ground : .black)
            // The time is white on the watch, whatever is under it.
            if text.tone == .amber, !isDimmed {
                // So is the small sign that it puts in front of that while the iPhone is away.
                Capsule().fill(Color(hex: Shade.ink.light))
                    .frame(width: screen.clock.width + 32, height: screen.clock.height + 7)
                    .position(x: screen.clock.midX - 7, y: screen.clock.midY)
            }
            // Text gives way before a line is out of sight, but never below its usual size while the sign can still get smaller
            // or go up next to the clock.
            ViewThatFits(in: .vertical) {
                ForEach(FaceWords<Buttons>.Limits.all(at: textSize), id: \.self) { limits in
                    FaceWords(text: text, problems: problems, isDimmed: isDimmed, height: screen.height, limits: limits)
                    {
                        buttons
                    }
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .topLeading) { if limits.sign == nil { smallSign } }
                }
            }
            .padding(.top, screen.clock.maxY + 2)
            .padding(.bottom, bottom)
            .padding(.horizontal, ring == nil ? 6 : 14)
            if let ring { RingView(shown: ring, mood: isDimmed ? .dimmed : mood).equatable() }
        }
        .frame(width: screen.width, height: screen.height)
        .foregroundStyle(isDimmed || !text.tone.isLoud ? .ink : text.tone.words)
    }

    private var bottom: Double { ring == nil ? FaceWords<Buttons>.atBottom : 16 }

    @ViewBuilder private var smallSign: some View {
        if let sign = text.sign {
            let side = screen.between(22, 26)
            sign.image.scaledToFit().rotationEffect(.degrees(text.turn)).frame(width: side, height: side)
                .foregroundStyle(isDimmed || !text.tone.isLoud ? text.tone.strong : text.tone.words)
                .offset(
                    x: screen.side(ringed: ring != nil) - 6, y: screen.clock.midY - screen.clock.maxY - 2 - side / 2)
        }
    }
}

extension BandText.Tone {
    /// It has the whole screen in its color.
    var isLoud: Bool { self == .amber || self == .red }

    /// The sign and the number on black.
    var strong: Color {
        switch self {
        case .green: .go
        case .amber: .amber
        case .red: .stop
        case .ink: .ink
        }
    }
}

/// The sign and everything under it.
struct FaceWords<Buttons: View>: View {
    /// How far text grows with the text size of the watch.
    struct Limits: Hashable {
        /// The word and the number.
        var large: DynamicTypeSize
        /// The lines under them.
        var small: DynamicTypeSize
        var titleLines: Int?
        /// How large it is. Nil when it is next to the clock.
        var sign: Double? = 1

        static var smallest: Limits { Limits(large: .xSmall, small: .large, titleLines: 1, sign: nil) }
        static var least: Limits { Limits(large: .xSmall, small: .xSmall, titleLines: 1, sign: nil) }
        /// Those that differ where the hiker has set this size.
        static func all(at size: DynamicTypeSize) -> [Limits] {
            [
                .init(large: .accessibility5, small: .accessibility5),
                .init(large: .accessibility1, small: .accessibility3),
                .init(large: .accessibility1, small: .accessibility1, sign: 0.7),
                .init(large: .xLarge, small: .accessibility1), .init(large: .xLarge, small: .accessibility1, sign: 0.7),
                .init(large: .xLarge, small: .xLarge), .init(large: .xLarge, small: .xLarge, sign: 0.8),
                .init(large: .xLarge, small: .accessibility3, sign: nil),
                .init(large: .xLarge, small: .accessibility1, sign: nil),
                .init(large: .xLarge, small: .xLarge, sign: nil), .init(large: .large, small: .large, sign: nil),
                smallest,
                least,
            ]
            .map {
                Limits(
                    large: min($0.large, size), small: min($0.small, size), titleLines: $0.titleLines, sign: $0.sign)
            }
            .once
        }
    }

    /// What stays free under the text.
    static var atBottom: CGFloat { 12 }

    let text: WristText
    var problems: [String] = []
    /// Passed on, as a view in here can be told something else than the face.
    let isDimmed: Bool
    /// Of the screen.
    let height: CGFloat
    let limits: Limits
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            if let size = limits.sign, let sign = text.sign {
                // The sign itself is a third of the height, or a quarter with a button under it. Its picture has a little room
                // around it.
                let picture = height * (sign == .arrow ? 0.4 : sign == .closed ? 0.3 : 0.22) * size
                sign.image.scaledToFit()
                    .rotationEffect(.degrees(text.turn))
                    .frame(height: picture)
                    .foregroundStyle(strong)
            }
            Text(text.title).font(.now).tightLines().dynamicTypeSize(...limits.large)
                // Two or three words stay on one line.
                .lineLimit(text.title.count <= 14 ? 1 : limits.titleLines)
                // Rather small than cut off, where there is only room for one.
                .minimumScaleFactor(limits.titleLines == 1 ? 0.6 : 0.75)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            details.dynamicTypeSize(...limits.small)
            // Each has its own room around it, so that none takes up nothing.
            if !isDimmed { VStack(spacing: 0) { Group { buttons }.padding(.top, 7) } }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
    }

    @ViewBuilder private var details: some View {
        if let closed = text.closed {
            // The closed part matters more than how far it is to somewhere, which gets smaller.
            Text(closed).font(.line).tightLines().fixedSize(horizontal: false, vertical: true)
                // The lines are so tight that the last one has no room of its own under it.
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 7)
                .foregroundStyle(isDimmed ? .stop : .white)
                .background(isDimmed ? .black : BandText.Tone.red.ground, in: .rect(cornerRadius: 10))
                .padding(.top, 2)
            line([text.number, text.note].compactMap(\.self).joined(separator: " "))
        } else {
            if let number = text.number {
                HStack(spacing: 6) {
                    if let way = text.way {
                        Sign.arrow.image.frame(width: 30, height: 30).rotationEffect(.degrees(way))
                    }
                    Text(number).font(.figure).tightLines().monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .dynamicTypeSize(...limits.large)
                }
                .foregroundStyle(strong)
            }
            if let note = text.note { line(note) }
        }
        ForEach(problems, id: \.self) { problem in
            Text(problem).font(.line).tightLines().foregroundStyle(.care)
                .fixedSize(horizontal: false, vertical: true)
                .padding(6).frame(maxWidth: .infinity)
                .background(.careGround, in: .rect(cornerRadius: 10))
                .padding(.top, 4)
        }
    }

    private func line(_ words: String) -> some View {
        Text(words.inShort).font(.line).tightLines().monospacedDigit().fixedSize(
            horizontal: false, vertical: true
        )
        .padding(.top, 2)
    }

    /// The sign and the number keep the color of what is happening on black.
    private var strong: Color { isDimmed || !text.tone.isLoud ? text.tone.strong : text.tone.words }
}
