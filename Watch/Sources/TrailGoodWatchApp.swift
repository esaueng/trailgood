import SwiftUI
import TrailKit
import WatchKit

/// Opens the trails at launch and not when a screen appears: watchOS starts the app again in the background after a
/// crash during a workout, and the hike has to go on being recorded with the wrist down.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    let model = WatchModel()

    func applicationDidFinishLaunching() { Task { await model.open() } }

    /// After a crash. `open` has everything to do with that already.
    func handleActiveWorkoutRecovery() { Task { await model.open() } }
}

@main
struct TrailGoodWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView().environment(delegate.model)
                .onChange(of: phase) { if phase == .active { delegate.model.sender.send() } }
        }
        .backgroundTask(.watchConnectivity) { await delegate.model.sender.takeAnswers() }
    }
}

private struct RootView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.state {
            case .opening: OpeningView()
            case .failed(let reason):
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The trails can’t be opened").font(.now).accessibilityAddTraits(.isHeader)
                        Text(reason)
                        Text("Your saved hikes still go to your iPhone.")
                    }
                    .font(.words).foregroundStyle(.ink)
                }
            case .ready(let pack):
                if let session = model.session {
                    HikePages(session: session).id(session.id)
                } else {
                    StartView(pack: pack)
                }
            }
        }
        .sheet(item: $model.ask) { AskView(ask: $0) }
        .alert(
            "Still hiking?",
            isPresented: Binding {
                model.forgotten != nil
            } set: {
                if !$0 { model.forgotten = nil }
            },
            presenting: model.forgotten
        ) { recording in
            Button("End and save") { Task { await model.finish(recording) } }
            Button("Keep hiking") { Task { await model.goOn(with: recording) } }
        } message: { recording in
            let began = Date(timeIntervalSince1970: recording.startedAt)
            Text(
                "Your hike on \(recording.hikeName) from \(Units.day(began)), \(began.formatted(date: .omitted, time: .shortened)) was never ended."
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
