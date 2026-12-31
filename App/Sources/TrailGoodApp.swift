import SwiftUI
import TrailKit

/// Opens the trails at launch and not when a screen appears: iOS can start the app again in the background after a
/// crash, and the hike has to go on being recorded with the phone still in a pocket.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()
    private lazy var watch = WatchLink(store: model.store, files: model.toWatch) { [model] in
        model.reload()
    }

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // iOS also starts the app in the background to hand over a hike from the watch.
        watch.onWord = { [model] in await model.hear($0) }
        watch.onParcel = { [model] in await model.hear($0) }
        watch.onReach = { [model] in model.companion.reachabilityChanged() }
        watch.onMap = { [model] in await model.watchHasTakenMap() }
        model.onHikeOver = { [watch] in watch.settle($0) }
        watch.activate()
        model.onEdition = { [watch] in watch.offer($0) }
        model.onOwnList = { [watch] in watch.ownListHasChanged() }
        model.hasWatchOwnList = { [watch] in watch.hasOwnList }
        model.paces.onChange = { [watch] in watch.send($0) }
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
            RootView().environment(delegate.model).modifier(InTheChosenColors())
                .modifier(SavesToHealth(model: delegate.model))
                .modifier(ScreenStaysOn(model: delegate.model))
                .onOpenURL { url in Task { await delegate.model.open(url) } }
        }
        // A map has come while the app was closed.
        .backgroundTask(.urlSession(LibraryEvents.session)) { await delegate.model.takeDownloads() }
    }
}

private struct InTheChosenColors: ViewModifier {
    @AppStorage(Colors.key) private var colors = Colors.phone
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: colors, initial: true) { colors.use() }
            // The window can come later than this view.
            .onChange(of: phase) { colors.use() }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        content
            .onChange(of: phase, initial: true) {
                switch phase {
                case .active: Task { await model.cameToFront() }
                case .background: model.wentAway()
                default: break
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .opening:
            OpeningView()
        case .failed(let reason):
            WithoutTrails(reason: reason)
        case .ready(let edition):
            FrameView(edition: edition)
                .tint(.lake)
                .modifier(Alerts())
                .task(id: phase) { if phase == .active { await model.whereabouts.look() } }
                .task(id: model.whereabouts.place) { await model.sortHikes() }
        }
    }
}

/// When the trails can't be opened, the saved hikes are still there.
private struct WithoutTrails: View {
    let reason: String
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { space in
            let room = SheetRoom(height: space.size.height, isWhole: false)
            ZStack {
                if let page = model.frame.pages.last {
                    PageView(page: page, edition: nil).environment(\.sheetRoom, room).padding(.top, 8)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("The trails can’t be opened").font(.name).accessibilityAddTraits(.isHeader)
                        Text(reason)
                        Text("Your saved hikes are still here.")
                        HikesView(edition: nil).padding(.horizontal, -18).padding(.top, 14)
                    }
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 18).padding(.top, 18)
                }
            }
        }
        .background(.paper)
        .tint(.lake)
    }
}

/// What the app has to ask or say on whichever screen is open.
private struct Alerts: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .alert(
                "Still hiking?",
                isPresented: Binding {
                    model.forgotten != nil
                } set: {
                    if !$0 { model.forgotten = nil }
                },
                presenting: model.forgotten
            ) { recording in
                Button("End and save") { model.finish(recording) }
                Button("Keep hiking") { Task { await model.goOn(with: recording) } }
            } message: {
                let began = Date(timeIntervalSince1970: $0.startedAt)
                Text(
                    "Y\($0.yourHike.dropFirst()) from \(Units.day(began)), \(began.formatted(date: .omitted, time: .shortened)) was never ended."
                )
            }
            .alert(
                "Something went wrong",
                isPresented: Binding {
                    model.problem != nil
                } set: {
                    if !$0 { model.problem = nil }
                },
                presenting: model.problem
            ) { _ in
                Button("OK") {}
            } message: {
                Text($0)
            }
    }
}
