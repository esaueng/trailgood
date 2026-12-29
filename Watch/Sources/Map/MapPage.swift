import SwiftUI
import TrailKit

/// The way to the full map in the list of the start screen.
struct MapRow: View {
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MapWords.title).font(.heading).foregroundStyle(.lake)
                Text(MapWords.entry).font(.words).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
            Image(systemName: "map.fill").font(.system(size: 18)).foregroundStyle(.lake).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
    }
}

/// The full map before a hike, over the whole screen.
struct MapPage: View {
    let edition: Edition
    let open: (Hike.ID) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { space in
            let size = CGSize(
                width: space.size.width + space.safeAreaInsets.leading + space.safeAreaInsets.trailing,
                height: space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom)
            FullMap(edition: edition, open: open) { dismiss() }
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
                .environment(\.screen, WatchScreen(size: size))
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
    }
}
