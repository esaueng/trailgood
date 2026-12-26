import SwiftUI

@main
struct TrailGoodApp: App {
    @State private var model = AppModel()

    init() { NetworkBlock.install() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.open() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        switch model.state {
        case .opening:
            ProgressView("Opening the offline map…")
        case .failed(let reason):
            ContentUnavailableView("Can’t open the offline map", systemImage: "map", description: Text(reason))
        case .ready(let pack):
            HikeListView(pack: pack)
                .fullScreenCover(item: $model.session) { FollowView(session: $0, pack: pack) }
        }
    }
}
