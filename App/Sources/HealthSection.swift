import SwiftUI
import TrailKit

/// Apple Health in Settings: the switch, what it does, and the hikes from before.
struct HealthSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let health = model.health
        if health.access != .unavailable {
            Text("Apple Health").font(.heading).padding(.top, 14).accessibilityAddTraits(.isHeader)
            Toggle(
                "Save hikes to Apple Health",
                isOn: Binding {
                    health.isOn
                } set: { on in
                    Task { await health.turn(on: on) }
                }
            )
            .tint(.lake)
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
            .background(.mist, in: .rect(cornerRadius: 18))
            if health.access == .refused { refused } else if health.gotNoAnswer { gotNoAnswer }
            Text(
                "Each hike you finish is added as a workout, with its distance, time and route. The Fitness app shows it too. TrailGood only adds hikes. It never reads your health data."
            )
            .foregroundStyle(.soft)
            Text(
                "Apple Health keeps its own copy. Your Health and iCloud settings decide whether that is synced to your other devices, and which apps may read it."
            )
            .foregroundStyle(.soft)
            Text(
                "This switch is for this iPhone. Your Apple Watch saves the hikes you record on it by itself, if you allowed that there. Your iPhone doesn’t save those a second time."
            )
            .foregroundStyle(.soft)
            if health.isOn { finished(health) }
        }
    }

    private var refused: some View {
        notice(
            "TrailGood isn’t allowed to save hikes to Apple Health. To allow it, open Settings, then Privacy & Security, then Health, then TrailGood, and turn on everything there."
        )
    }

    private var gotNoAnswer: some View {
        notice("Apple Health hasn’t allowed this yet, so no hikes are saved there. Turn it on to be asked again.")
    }

    private func notice(_ text: String) -> some View {
        Text(text).foregroundStyle(.care)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.careGround, in: .rect(cornerRadius: 18))
    }

    /// The hikes that aren't there yet, such as those from before it was turned on.
    @ViewBuilder private func finished(_ health: HealthHikes) -> some View {
        let missing = model.recordings.count { $0.healthWorkout == nil && $0.isForHealth }
        if let progress = health.progress {
            HStack(spacing: 12) {
                ProgressView()
                Text(
                    progress.all > 1
                        ? "Adding your hikes: \(progress.done) of \(progress.all)" : "Adding your hikes"
                )
            }
            .frame(minHeight: 64)
            .accessibilityElement(children: .combine)
        } else {
            if let result = health.result {
                if result.saved > 0 {
                    Text(result.saved == 1 ? "1 hike added." : "\(result.saved) hikes added.").fontWeight(.semibold)
                }
                if result.left > 0 {
                    Text(
                        "\(result.left == 1 ? "1 hike" : "\(result.left) hikes") couldn’t be added yet. TrailGood tries again when you open it."
                    )
                }
            }
            if missing > 0 {
                Button(missing == 1 ? "Add 1 finished hike" : "Add \(missing) finished hikes") {
                    Task { await health.addFinished() }
                }
                .buttonStyle(.outline)
            }
        }
    }
}
