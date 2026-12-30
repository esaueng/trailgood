import SwiftUI
import TrailKit

/// Apple Health: the switch for hikes, what it does, and the hikes from before. And the one for the heart rate.
struct HealthView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let health = model.health
        SheetPage {
            SettingsTitle(title: "Apple Health")
        } content: {
            SettingsList {
                SwitchLine(
                    "Save hikes to Apple Health", "Only adds your hikes, and reads nothing.",
                    isOn: Binding {
                        health.isOn
                    } set: { on in
                        Task { await health.turn(on: on) }
                    })
            }
            .padding(.top, 12)
            if health.access == .refused {
                CareNotice(
                    "TrailGood isn’t allowed to save hikes to Apple Health. To allow it, open Settings, then Privacy & Security, then Health, then TrailGood, and turn on everything there."
                )
            } else if health.gotNoAnswer {
                CareNotice(
                    "Apple Health hasn’t allowed this yet, so no hikes are saved there. Turn it on to be asked again.")
            }
            if health.isOn { finished(health).foregroundStyle(.ink).padding(.top, 14) }
            SmallPrint(
                "Each hike you finish is added as a workout, with its distance, time and route. The Fitness app shows it too."
            )
            SmallPrint(
                "Apple Health keeps its own copy. Your Health and iCloud settings decide whether that is synced to your other devices, and which apps may read it."
            )
            SmallPrint(
                "This switch is for this iPhone. Your Apple Watch saves the hikes you record on it by itself, if you allowed that there. Your iPhone doesn’t save those a second time."
            )
            heartRate
        }
        .onMap(MapScene())
    }

    @ViewBuilder private var heartRate: some View {
        let hearts = model.hearts
        GroupName("Heart rate")
        SettingsList {
            SwitchLine(
                "Show heart rate", "On the page of a finished hike. Reads only your heart rate.",
                isOn: Binding {
                    hearts.isOn
                } set: { on in
                    Task { await hearts.turn(on: on) }
                })
        }
        if hearts.gotNoAnswer {
            CareNotice("Apple Health has no answer from you yet, so nothing is read. Turn it on to be asked again.")
        }
        SmallPrint(
            "TrailGood reads the heart rates from the time of a hike each time it shows its page. It keeps none of them, and gives them to nobody."
        )
        SmallPrint(
            "Apple doesn’t tell an app when it isn’t allowed to read. If your hikes show no heart rate, open Settings, then Privacy & Security, then Health, then TrailGood."
        )
        SmallPrint(
            "During a hike your iPhone gets your heart rate straight from your Apple Watch, if you allowed it there. This switch doesn’t change that."
        )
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
            VStack(alignment: .leading, spacing: 10) {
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
}
