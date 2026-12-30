import AppIntents
import OSLog
import SwiftUI
import TrailKit

/// The Action button of an Apple Watch Ultra, for whoever has chosen TrailGood for it in the settings of the watch. What a press does
/// is up to `ActionPress`.
///
/// watchOS only ever learns that a hike can be started and that there is a way back: never which hike, or where.
@MainActor
enum ActionButton {
    /// The one of the app. watchOS opens that before it says that the button was pressed.
    static var model: WatchModel?
    /// One after the other, so that the end of a hike takes nothing back from the next.
    private static var telling: Task<Void, Never>?
    private nonisolated static let log = Logger(subsystem: "app.trailgood", category: "button")

    /// During a workout a press does what the app has named last. It has to be named for each one anew, however that began.
    /// Afterwards nothing about it is kept.
    static func leadsBack(_ isHiking: Bool) {
        telling = Task { [telling] in
            await telling?.value
            do {
                if isHiking {
                    try await StartHikeIntent().donate(result: .result(actionButtonIntent: WayBackIntent()))
                } else {
                    try await IntentDonationManager.shared.deleteDonations(matching: .intentType(StartHikeIntent.self))
                }
            } catch {
                log.error("The Action button doesn’t know: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    #if DEBUG
        /// No test can press the real one. This sends what watchOS would.
        static var isOnScreen: Bool { UserDefaults.standard.bool(forKey: "hasActionButtonOnScreen") }

        struct InTests: View {
            var body: some View {
                Button {
                    Task {
                        if WristWorkout.shared.isRunning {
                            _ = try? await WayBackIntent().perform()
                        } else {
                            _ = try? await StartHikeIntent().perform()
                        }
                    }
                } label: {
                    Color.white.opacity(0.02).frame(width: 14, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("action-button-in-tests")
            }
        }
    #endif
}

/// watchOS wants to know what kinds of workout there are. There is one.
enum HikeStyle: String, AppEnum {
    case hike

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Hike"
    static let caseDisplayRepresentations: [HikeStyle: DisplayRepresentation] = [
        .hike: DisplayRepresentation(title: "Start a hike", subtitle: "Where a trail begins")
    ]
}

struct StartHikeIntent: StartWorkoutIntent {
    static let title: LocalizedStringResource = "Start a hike"
    static let suggestedWorkouts = [StartHikeIntent()]

    @Parameter(title: "Hike") var workoutStyle: HikeStyle

    init() { workoutStyle = .hike }

    var displayRepresentation: DisplayRepresentation {
        HikeStyle.caseDisplayRepresentations[workoutStyle] ?? "Start a hike"
    }

    @MainActor func perform() async throws -> some IntentResult {
        await ActionButton.model?.press(.startHike)
        return .result()
    }
}

struct WayBackIntent: AppIntent {
    static let title: LocalizedStringResource = "Way back"
    static let supportedModes: IntentModes = .foreground

    @MainActor func perform() async throws -> some IntentResult {
        await ActionButton.model?.press(.wayBack)
        return .result()
    }
}
