import SwiftUI

/// What is happening now, to be read in one glance. As large as the screen.
struct TrailFace<Buttons: View>: View {
    let text: WristText
    /// Something that is wrong with the recording.
    var problems: [String] = []
    /// Only where the hiker has to choose.
    @ViewBuilder var buttons: Buttons
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        GeometryReader { space in
            // Of the whole screen, also under the clock.
            let height = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
            let room = space.size.height
            // Text gives way before a line is out of sight: first the word and the number, which are large anyway.
            ViewThatFits(in: .vertical) {
                all(of: height, in: room, large: .accessibility5, small: .accessibility5)
                all(of: height, in: room, large: .large, small: .accessibility5)
                all(of: height, in: room, large: .xSmall, small: .accessibility5)
                all(of: height, in: room, large: .xSmall, small: .large)
                all(of: height, in: room, large: .xSmall, small: .large, titleLines: 1)
                // With buttons. Or near a closed part, which then has to be in sight.
                ScrollView {
                    all(of: height, in: room, large: .large, small: text.closed == nil ? .accessibility5 : .large)
                }
            }
        }
        .foregroundStyle(isDimmed ? .ink : text.tone.words)
        .containerBackground(isDimmed ? .black : text.tone.ground, for: .tabView)
    }

    /// - Parameters:
    ///   - large: How far the word and the number grow with the text size of the watch.
    ///   - small: The same for the lines under them.
    private func all(
        of height: CGFloat, in room: CGFloat, large: DynamicTypeSize, small: DynamicTypeSize,
        titleLines: Int? = nil
    ) -> some View {
        VStack(spacing: 2) {
            if let sign = text.sign {
                // The sign itself is a third of the height. Its picture has a little room around it.
                let picture = height * (sign == .tick ? 0.46 : 0.4)
                sign.image.scaledToFit()
                    .rotationEffect(.degrees(text.turn))
                    .frame(height: picture)
                    .padding(.vertical, (height / 3 - picture) / 2)
                    .foregroundStyle(strong)
            }
            Text(text.title).font(.now).lineHeight(.tight).dynamicTypeSize(...large)
                .lineLimit(titleLines).minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            // In a break the buttons matter more than what a break is.
            if text.sign == .paused { choices }
            details(large).dynamicTypeSize(...small)
            if text.sign != .paused { choices }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: room)
        .padding(.horizontal, 6)
    }

    @ViewBuilder private var choices: some View {
        // Each has its own room around it, so that none takes up nothing.
        if !isDimmed { VStack(spacing: 0) { Group { buttons }.padding(.vertical, 4) } }
    }

    @ViewBuilder private func details(_ large: DynamicTypeSize) -> some View {
        if let closed = text.closed {
            // The closed part matters more than how far it is to somewhere, which gets smaller.
            Text(closed).font(.line).lineHeight(.tight).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .foregroundStyle(isDimmed ? .stop : .white)
                .background(isDimmed ? .black : BandText.Tone.red.ground, in: .rect(cornerRadius: 10))
            Text([text.number, text.note].compactMap(\.self).joined(separator: " ")).font(.line).lineHeight(.tight)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        } else {
            if let number = text.number {
                HStack(spacing: 6) {
                    if let way = text.way {
                        Sign.arrow.image.frame(width: 30, height: 30).rotationEffect(.degrees(way))
                    }
                    Text(number).font(.figure).lineHeight(.tight).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .dynamicTypeSize(...large)
                }
                .foregroundStyle(strong)
            }
            if let note = text.note {
                Text(note).font(.line).lineHeight(.tight).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(problems, id: \.self) { problem in
            Text(problem).font(.line).foregroundStyle(.care).fixedSize(horizontal: false, vertical: true)
                .padding(8).frame(maxWidth: .infinity)
                .background(.careGround, in: .rect(cornerRadius: 10))
                .padding(.top, 6)
        }
    }

    /// The sign and the number keep the color of what is happening on the dimmed display, where the ground is black.
    private var strong: Color {
        guard isDimmed else { return text.tone.words }
        return switch text.tone {
        case .green: .go
        case .amber: .amber
        case .red: .stop
        case .ink: .ink
        }
    }
}
