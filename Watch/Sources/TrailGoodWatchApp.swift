import HealthKit
import SwiftUI
import TrailKit
import UserNotifications
import WatchKit

/// Opens the trails at launch and not when a screen appears: watchOS starts the app again in the background after a
/// crash during a workout, and the hike has to go on being recorded with the wrist down.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    let model: WatchModel

    override init() {
        #if DEBUG
            // Before anything reads them. A UI test can't take back what another one has picked.
            if UserDefaults.standard.bool(forKey: "asNew") { WatchModel.forgetFirstSteps() }
        #endif
        model = WatchModel()
        super.init()
        ActionButton.model = model
    }

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        model.app(isInFront: WKApplication.shared().applicationState != .background)
        Task { await model.open() }
    }

    func applicationWillEnterForeground() { model.app(isInFront: true) }
    func applicationDidBecomeActive() { model.app(isInFront: true) }
    func applicationDidEnterBackground() { model.app(isInFront: false) }

    /// After a crash. `open` has everything to do with that already.
    func handleActiveWorkoutRecovery() { Task { await model.open() } }

    /// A hike has started on the iPhone, which has opened the app for it.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) { Task { await model.wake() } }
}

extension WatchDelegate: UNUserNotificationCenterDelegate {
    /// With the wrist down the app is still in front for a while, and watchOS then says nothing by itself. A warning only
    /// becomes a notification while nobody looks.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

@main
struct TrailGoodWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView().environment(delegate.model)
                // Also on its way off the screen: watchOS only wakes the app for hikes that wait while it isn't in front.
                .onChange(of: phase) { if phase != .inactive { Task { await delegate.model.sendWaiting() } } }
        }
        .backgroundTask(.watchConnectivity) { await delegate.model.takeFromPhone() }
        .backgroundTask(.appRefresh(HikeSender.refresh)) {
            await delegate.model.takeFromPhone()
            await delegate.model.sendWaiting()
        }
    }
}

struct RootView: View {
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
            case .ready(let edition):
                if let session = model.session {
                    HikePages(session: session).id(session.id)
                } else if let step = model.firstStep {
                    FirstOpening(step: step)
                } else {
                    StartView(
                        edition: edition, nearby: model.nearbyAtFirst, own: model.own.list, word: model.own.word)
                }
            }
        }
        #if DEBUG
            .overlay(alignment: .leading) { if ActionButton.isOnScreen { ActionButton.InTests() } }
        #endif
        .sheet(item: $model.ask) { AskView(ask: $0) }
        .environment(\.screen, WatchScreen(size: WKInterfaceDevice.current().screenBounds.size))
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
                "Y\(recording.yourHike.dropFirst()) from \(Units.day(began)), \(began.formatted(date: .omitted, time: .shortened)) was never ended."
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
