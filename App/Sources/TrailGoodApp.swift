import SwiftUI

/// Opens the pack at launch and not when a screen appears: iOS can start the app again in the background after a
/// crash, and the hike has to go on being recorded with the phone still in a pocket.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        Task { await model.open() }
        return true
    }
}

@main
struct TrailGoodApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    init() { NetworkBlock.install() }

    var body: some Scene {
        WindowGroup {
            RootView().environment(delegate.model)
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
            NavigationStack {
                ContentUnavailableView {
                    Label("Can’t open the offline map", systemImage: "map")
                } description: {
                    Text(reason)
                } actions: {
                    NavigationLink("My hikes") { SavedHikesView() }
                }
            }
        case .ready(let pack):
            HikeListView(pack: pack)
                .fullScreenCover(item: $model.session) { FollowView(session: $0, pack: pack) }
        }
    }
}
