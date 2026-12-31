import SwiftUI
import TrailKit

/// A small see-through button at the edge of the map. More of it can be touched than seen.
struct MapButton: View {
    let sign: String
    let name: String
    let across: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: sign).font(.system(size: 14, weight: .bold)).foregroundStyle(.lake)
                .frame(width: across, height: across)
                .background(Color(hex: Shade.paper.dark).opacity(0.62), in: .circle)
                .padding(9).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// What there is to know of a trail on the map, at the bottom of the screen. During a hike it can't be opened: only one hike is
/// under way at a time.
struct MapCard: View, Equatable {
    let hike: Hike
    /// m. Nil when nobody knows.
    let away: Double?
    let index: Int
    let count: Int
    /// The radius of its corners.
    let corner: Double
    let open: (() -> Void)?
    let next: () -> Void
    let close: () -> Void
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    /// Finding the size of its words takes long, so it is only done again when they are others. What the buttons do is the same as
    /// long as that is.
    static nonisolated func == (a: MapCard, b: MapCard) -> Bool {
        MainActor.assumeIsolated {
            a.hike == b.hike && a.away.map(MapWords.away) == b.away.map(MapWords.away) && a.index == b.index
                && a.count == b.count && a.corner == b.corner && (a.open == nil) == (b.open == nil)
        }
    }

    /// The largest text at which some of the map is still in sight above the card, and nothing comes near the clock.
    private static let sizes = [DynamicTypeSize.accessibility1, .xxxLarge, .xxLarge, .xLarge, .large]
    /// Over the first line and under the last.
    private static let high = 9.0

    var body: some View {
        #if DEBUG
            let _ = MapTally.count(.card)
        #endif
        AtMost(height: screen.height - screen.clock.maxY - screen.between(44, 62)) {
            ViewThatFits(in: .vertical) {
                ForEach(textSize.different(Self.sizes), id: \.self) { size in card.dynamicTypeSize(...size) }
            }
        }
        .accessibilityAction(.escape, close)
    }

    private var card: some View {
        let text = MapCardText(hike)
        return VStack(alignment: .leading, spacing: 0) {
            if let open {
                Button(action: open) { words(text) }.buttonStyle(.plain).accessibilityIdentifier("map-card")
            } else {
                words(text).accessibilityElement(children: .combine).accessibilityIdentifier("map-card")
            }
        }
        .overlay(alignment: .bottomTrailing) { if count > 1 { nextButton } }
        .background(Color(hex: Shade.paper.dark).opacity(0.93), in: .rect(cornerRadius: corner))
    }

    /// From its edge to where the first and the last line can begin without a corner cutting into them.
    private var side: Double {
        let missing = max(corner - Self.high - 2, 0)
        return max(screen.between(13, 16), (corner - (corner * corner - missing * missing).squareRoot()).rounded(.up))
    }

    /// Next to the last line. More of it can be touched than seen.
    private var nextButton: some View {
        Button(action: next) {
            nextWords.foregroundStyle(.lake)
                .padding(.trailing, side).padding(.bottom, Self.high).padding(.leading, 10)
                .frame(minWidth: 62, minHeight: 48, alignment: .bottomTrailing).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(MapWords.next), \(index + 1) of \(count)")
        .accessibilityIdentifier("map-card-next")
    }

    private var nextWords: some View {
        HStack(spacing: 3) {
            Text(MapWords.number(index, of: count))
            Image(systemName: "chevron.right").imageScale(.small).fontWeight(.heavy)
        }
        .font(.own(.bold, 13)).lineLimit(1).fixedSize()
    }

    private func words(_ text: MapCardText) -> some View {
        let notice = NoticeText(hike)
        return VStack(alignment: .leading, spacing: 1) {
            // Never cut off: many names only differ at the end.
            OneLine { Text(text.name) }.font(.own(.bold, 16)).tightLines().foregroundStyle(.ink)
            OneLine { Text(text.length) }.tightLines().foregroundStyle(.ink)
                .accessibilityElement().accessibilityLabel(hike.summary)
            if notice.brief != nil { OneLine { NoticeFlag(notice: notice) } }
            if hike.mayBePrivate != nil { OneLine { LandTitle(font: .own(.semibold, 13)) } }
            if away != nil || count > 1 {
                HStack(spacing: 8) {
                    if let away { OneLine(least: .xSmall) { AwayLine(away, there: MapWords.there) } }
                    Spacer(minLength: 0)
                    // Where the button for the next trail is.
                    if count > 1 { nextWords.hidden() }
                }
            }
        }
        .font(.own(.semibold, 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, side).padding(.vertical, Self.high)
        .contentShape(.rect)
    }
}

/// Only says how much room there is, and is as large as what is in it.
private struct AtMost: Layout {
    let height: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}
