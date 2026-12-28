import SwiftUI
import TrailKit

/// What "Your pace" comes from, in one line.
extension PersonalPace {
    var source: String {
        if basis.isSetByHand { return "Set by you" }
        if basis.hikes == 0 { return "The usual pace, until you’ve been on a few hikes" }
        return "Learned from \(basis.hikes == 1 ? "1 hike" : "\(basis.hikes) hikes")"
    }

    /// An hour or a mile at a time is what the slider moves by: a tenth of what is said.
    static func fromHour(_ speed: Double) -> Double { 3600 / (speed * Units.longUnit) }
    static func inAnHour(_ level: Double) -> Double { 3600 / level / Units.longUnit }
}

/// How fast the hiker usually is: learned or set by hand, and what that means.
struct PaceView: View {
    @Environment(AppModel.self) private var model
    /// Miles or kilometers an hour, while the hiker sets it. Nil until they have moved it.
    @State private var wanted: Double?
    @State private var hasFailed = false
    @State private var asksToForget = false

    var body: some View {
        let paces = model.paces
        let isByHand = paces.pace.basis.isSetByHand
        let pace = wanted.map { paces.learned.set(byHand: PersonalPace.fromHour($0)) } ?? paces.pace
        SheetPage {
            SettingsTitle(title: "Your pace")
            VStack(alignment: .leading, spacing: 0) {
                Segments(
                    name: "Your pace", choices: [(false, "Automatic"), (true, "Set it myself")],
                    chosen: Binding {
                        isByHand
                    } set: { byHand in
                        wanted = nil
                        save(byHand ? paces.pace.level : nil)
                    })
                VStack(alignment: .leading, spacing: 0) {
                    Text(Units.speed(pace.level)).font(.custom("NationalPark-ExtraBold", size: 44, relativeTo: .largeTitle))
                        .monospacedDigit().contentTransition(.numericText())
                        .animation(.smooth(duration: 0.2), value: Units.speed(pace.level))
                    Text("\(Units.minutes(pace.level)) on level ground").foregroundStyle(.soft)
                }
                .padding(.top, 14)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("pace")
                if isByHand { slider(pace.level) }
                Text(isByHand ? "Used for every time in the app, until you switch back." : "\(paces.pace.source).")
                    .padding(.top, 10)
                if hasFailed { CareNotice("That didn’t work. Try again.") }
            }
            .foregroundStyle(.ink).padding(.top, 10)
        } content: {
            GroupName("How long that takes")
            SettingsList {
                ForEach(Self.walks, id: \.name) { walk in
                    if let time = pace.forecast(for: walk.distance, climb: .init(up: walk.up, down: walk.up))?.time {
                        FactLine(walk.name, "About \(Units.duration(hours: time / 3600))")
                    }
                }
            }
            GroupName("How it works")
            Text(
                "TrailGood starts from \(Units.isMetric ? "3.2 kilometers" : "two miles") an hour, and half an hour more for every \(Units.isMetric ? "300 meters" : "1,000 feet") up. It learns from your own hikes: how fast you walk on level ground, uphill and downhill, and how long you rest. On the trail, today’s pace counts too."
            )
            .foregroundStyle(.ink)
            SmallPrint("All of it stays on this iPhone and your Apple Watch.")
            if paces.learned.basis.hikes > 0 {
                Button("Forget what it learned") { asksToForget = true }.buttonStyle(QuietButton(color: .stop))
                    .padding(.top, 14)
            }
        }
        .onMap(MapScene())
        // Not for every step of a finger, and also when VoiceOver moves it.
        .task(id: wanted) {
            guard let wanted else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { save(PersonalPace.fromHour(wanted)) }
        }
        .sheet(isPresented: $asksToForget) {
            AskSheet(
                title: "Forget what it learned?",
                texts: [
                    "None of your hikes until now count for your pace any more. The hikes stay, and so does a pace you set yourself. You can’t undo this."
                ]
            ) {
                Button("Forget it") {
                    asksToForget = false
                    Task { hasFailed = await !paces.forget() }
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToForget = false }.buttonStyle(.main)
            }
        }
    }

    private func save(_ level: Double?) { Task { hasFailed = await !model.paces.set(byHand: level) } }

    private func slider(_ level: Double) -> some View {
        // To a tenth inside of what can be set.
        let range = PersonalPace.inAnHour(PersonalPace.settable.upperBound)...PersonalPace.inAnHour(PersonalPace.settable.lowerBound)
        let steps = (range.lowerBound * 10).rounded(.up) / 10...(range.upperBound * 10).rounded(.down) / 10
        return Slider(
            value: Binding {
                min(max(PersonalPace.inAnHour(level), steps.lowerBound), steps.upperBound)
            } set: {
                wanted = ($0 * 10).rounded() / 10
            }, in: steps, step: 0.1
        ) { Text("Your pace") }
        .tint(.lake).frame(minHeight: 48).padding(.top, 8)
        .accessibilityValue(Units.spoken(Units.speed(level)))
    }

    /// Walks as people know them, in their units: m, and m up.
    private static var walks: [(name: String, distance: Double, up: Double)] {
        let foot = 0.3048
        return Units.isMetric
            ? [("5 km, level", 5000, 0), ("5 km, 150 m up", 5000, 150), ("10 km, 250 m up", 10_000, 250)]
            : [
                ("3 miles, level", 3 * Units.mile, 0), ("3 miles, 500 ft up", 3 * Units.mile, 500 * foot),
                ("6 miles, 800 ft up", 6 * Units.mile, 800 * foot),
            ]
    }
}
