import SwiftUI
import TrailKit

/// The trail that begins where the hiker stands, on top of the list: its map, and "Start hike" at the bottom of the first screen.
struct TrailheadCard<Map: View, First: View>: View {
    let near: Nearby
    let edition: Edition
    /// Leads to the page of the trail.
    @ViewBuilder var map: Map
    /// What has to be read before the button.
    @ViewBuilder var first: First
    @Environment(\.screen) private var screen

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            map
            first
            if near.hike.access.status != .closed {
                StartButton(hike: near.hike, height: screen.startHeight)
                    // Larger letters would make it higher than the room it has.
                    .dynamicTypeSize(...(screen.isSmall ? .accessibility1 : .accessibility5))
                    // The row is 2 points from the edge.
                    .padding(.horizontal, max(screen.side(ofButtonAbove: 5) - 2, 0))
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}

/// The map of it with the hiker on it, and under the walk its name, how long it is, and what is closed.
struct TrailheadMap: View {
    let near: Nearby
    /// The edition that `near` is from. While the list is moved that can be an older one.
    let from: Int
    let edition: Edition
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen
    /// All of it, a moment after its outline. From which edition, as a newer one can have other closures.
    @State private var full: (ground: MapGround, edition: Int)?
    @State private var outline: MapGround
    @State private var words = 60.0

    init(near: Nearby, from: Int, edition: Edition) {
        (self.near, self.from, self.edition) = (near, from, edition)
        _outline = State(initialValue: MapGround(near.hike))
    }

    var body: some View {
        let hike = near.hike
        let known = full.flatMap { $0.edition == edition.number ? $0.ground : nil }
        Fitting {
            VStack(alignment: .leading, spacing: 1) {
                // Never cut off: many names only differ at the end.
                Text(hike.name).font(.own(.heavy, screen.between(17, 21), like: .title3)).tightLines()
                // On one line, so that the map has room. Its page says the rest.
                OneLine(least: .xSmall) { Text(hike.lengthLine(for: model.sender.pace).inShort) }
                OneLine(least: .xSmall) {
                    VStack(alignment: .leading, spacing: 1) {
                        NoticeFlag(notice: NoticeText(hike))
                        if hike.mayBePrivate != nil { LandTitle(font: .words) }
                    }
                }
            }
            .foregroundStyle(.ink).font(.words)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.bottom, screen.between(6, 9))
            .onGeometryChange(for: Double.self) {
                $0.size.height
            } action: {
                words = $0
            }
        }
        .frame(height: height - Self.leastMap, alignment: .bottom)
        .frame(minHeight: whole, alignment: .bottom)
        .background {
            // The walk is above the words, not under them.
            DrawnMap(
                ground: known ?? outline, me: model.whereabouts.place.map { DrawnMap.Me(place: $0) },
                margin: EdgeInsets(top: 11, leading: 18, bottom: words + 6, trailing: 18), share: 0.8
            )
            .overlay(alignment: .bottom) {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0), location: 0),
                        .init(color: .black.opacity(0.75), location: 0.25),
                        .init(color: .black.opacity(0.85), location: 1),
                    ], startPoint: .top, endPoint: .bottom
                )
                .frame(height: words + 12)
            }
        }
        .clipShape(.rect(cornerRadius: 22))
        .contentShape(.rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [
                hike.name, near.awayText, hike.summary, NoticeText(hike).brief,
                hike.mayBePrivate.map { _ in LandText.title },
            ]
            .compactMap(\.self).joined(separator: ", ")
        )
        .accessibilityIdentifier("trailhead")
        .task(id: "\(near.id)-\(from)-\(edition.number)") {
            outline = MapGround(near.hike)
            if let all = try? await edition.hike(near.id) { full = (MapGround(all), edition.number) }
        }
    }

    /// How high the walk is at least.
    private static let leastMap = 34.0

    /// With so many words that the button has no room any more it begins below the edge, not cut in half by it.
    private var whole: Double {
        words + Self.leastMap <= height + 1 ? height : max(words + 60, height + screen.startHeight + 16)
    }

    /// What is left of the first screen over the button.
    private var height: Double { screen.height - screen.clock.maxY - 8 - 5 - screen.startHeight - 6 }
}
