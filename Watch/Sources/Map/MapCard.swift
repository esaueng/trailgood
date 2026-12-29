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
struct MapCard: View {
    let hike: Hike
    /// m. Nil when nobody knows.
    let away: Double?
    let index: Int
    let count: Int
    let open: (() -> Void)?
    let next: () -> Void
    let close: () -> Void
    @Environment(\.screen) private var screen

    var body: some View {
        let text = MapCardText(hike, away: away)
        Group {
            if let open {
                Button(action: open) { words(text) }.buttonStyle(.plain)
            } else {
                words(text).accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("map-card")
        .overlay(alignment: .bottomTrailing) { if count > 1 { nextButton } }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(hex: Shade.paper.dark).opacity(0.93), in: .rect(cornerRadius: screen.corner - 7))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityAction(.escape, close)
    }

    /// How wide the button for the next trail is.
    private static let side = 50.0

    private var nextButton: some View {
        Button(action: next) {
            VStack(spacing: 2) {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold))
                Text(MapWords.number(index, of: count)).font(.own(.semibold, 13)).lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .foregroundStyle(.lake)
            .padding(.trailing, 6)
            .frame(width: Self.side, height: 58).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(MapWords.next), \(MapWords.number(index, of: count))")
        .accessibilityIdentifier("map-card-next")
    }

    private func words(_ text: MapCardText) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            // Never cut off: many names only differ at the end.
            Text(text.name).font(.own(.bold, 16)).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(text.summary).foregroundStyle(.ink).lineLimit(2).minimumScaleFactor(0.6)
                // Each of these is a few words, and stays on its line.
                Group {
                    if let away = text.away { Text(away).foregroundStyle(.soft) }
                    NoticeFlag(notice: NoticeText(hike))
                    if hike.mayBePrivate != nil { LandTitle(font: .own(.semibold, 13)) }
                }
                .lineLimit(1).minimumScaleFactor(0.5)
            }
            .padding(.trailing, count > 1 ? Self.side - 6 : 0)
        }
        .font(.own(.semibold, 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, screen.between(13, 16)).padding(.trailing, 8).padding(.vertical, 9)
        .contentShape(.rect)
    }
}
