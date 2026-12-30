import SwiftUI
import TrailKit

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
