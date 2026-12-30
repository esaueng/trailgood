import SwiftUI
import TrailKit

/// What most open the watch for, next to each other and in sight at once: a hike right where they are, without a trail, and the
/// full map. With the largest text sizes they are over each other.
struct StartTiles: View {
    let openMap: () -> Void
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 5))
        let height = screen.between(52, 64)
        layout {
            Button {
                model.startWithoutTrail()
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    OneLine(least: .xSmall) {
                        Text(model.starting == Hike.ownWay ? "Finding you" : "Start a hike")
                    }
                    .font(.own(.bold, screen.between(16, 20), like: .title3))
                    OneLine(least: .xSmall) { Text("No trail needed") }.font(screen.isSmall ? .footnote : .words)
                }
                .padding(.leading, screen.between(8, 12)).padding(.trailing, screen.between(4, 8)).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: .infinity, alignment: .leading)
            }
            .buttonStyle(Tile(isMain: true))
            .disabled(model.starting != nil)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("start-anywhere")
            Button(action: openMap) {
                VStack(spacing: 1) {
                    Image(systemName: "map.fill").font(.system(size: screen.between(18, 21))).foregroundStyle(.lake)
                        .accessibilityHidden(true)
                    OneLine(least: .xSmall) { Text(MapWords.title) }.font(.own(.bold, 15))
                }
                .padding(.horizontal, 3).padding(.vertical, 6)
                .frame(maxWidth: isLarge ? .infinity : screen.between(47, 64), minHeight: height, maxHeight: .infinity)
            }
            .buttonStyle(Tile())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("open-map")
        }
        // Both as high as the higher one.
        .fixedSize(horizontal: false, vertical: true)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    private struct Tile: ButtonStyle {
        var isMain = false
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isMain ? .onLake : .ink)
                .background(isMain ? .lake : .mist, in: .rect(cornerRadius: 22))
                .contentShape(.rect(cornerRadius: 22))
                .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.6)
        }
    }
}
