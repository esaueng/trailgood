import SwiftUI
import TrailKit

/// What most open the watch for, next to each other and in sight at once: a hike right where they are, without a trail, and the
/// full map.
struct StartTiles: View {
    /// The trail of a trailhead is right above, with a button of its own.
    let isUnderATrail: Bool
    let openMap: () -> Void
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen

    static let startsAnywhere = "Start a hike, no trail needed"

    var body: some View {
        let height = screen.between(50, 60)
        HStack(spacing: 5) {
            Button {
                model.startWithoutTrail()
            } label: {
                if model.starting == Hike.ownWay {
                    Waiting(words: "Finding you")
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "figure.hiking").imageScale(.medium)
                        Text(isUnderATrail ? "No trail" : "Start").lineLimit(1).minimumScaleFactor(0.6)
                    }
                    // Two words have no room in larger letters there.
                    .dynamicTypeSize(...(isUnderATrail && screen.isSmall ? .large : .accessibility5))
                }
            }
            .buttonStyle(MainButton(height: height, least: .xSmall))
            .disabled(model.starting != nil)
            .accessibilityLabel(model.starting == Hike.ownWay ? "Finding you" : Self.startsAnywhere)
            .accessibilityIdentifier("start-anywhere")
            SignButton(
                symbol: "map.fill", name: MapWords.title, width: screen.between(52, 66), height: height, action: openMap
            )
            .accessibilityIdentifier("open-map")
        }
        // Both as high as the higher one.
        .fixedSize(horizontal: false, vertical: true)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}
