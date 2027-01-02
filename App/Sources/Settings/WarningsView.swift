import SwiftUI
import TrailKit

struct WarningsView: View {
    @State private var tried: BandText?
    @State private var mayNotify = true
    @State private var isTrying = false

    var body: some View {
        let choice = WarningChoices.choice
        SheetPage {
            SettingsTitle(title: "Warnings and safety")
        } content: {
            GroupName("Warn me when").padding(.top, -12)
            SettingsList {
                SwitchLine(
                    "I leave the trail", "Or my own route. The screen says so all the same.",
                    isOn: choice.binding(\.offTrail))
                FactLine("A closed part is ahead", "Always")
                SwitchLine(
                    "A turn comes", "On a walk to follow. The screen says so all the same.",
                    isOn: choice.binding(\.turns))
                SwitchLine("It gets dark before I’m back", isOn: choice.binding(\.dark))
                SwitchLine(
                    "Rain or a storm comes", "From the last forecast this iPhone got. Your watch has none.",
                    isOn: choice.binding(\.rain))
                SwitchLine("The battery gets low", isOn: choice.binding(\.battery))
            }
            GroupName("How")
            SettingsList {
                FactLine("Vibration, and a tap on the wrist", "Always")
                SwitchLine("Sound", "Silent mode turns it off too.", isOn: choice.binding(\.sound))
            }
            Button("Try a warning") { Task { await tryOne() } }.buttonStyle(.outline).disabled(isTrying)
                .padding(.top, 14)
            if let tried { TriedBand(text: tried).padding(.top, 10).transition(.opacity) }
            if !mayNotify {
                CareNotice(
                    "iOS doesn’t let TrailGood warn you while your iPhone is locked. To allow it, open Settings, then Notifications, then TrailGood."
                )
            }
            GroupName("Safety")
            Text("TrailGood can’t call for help. In an emergency, call 911.")
                .fontWeight(.semibold).foregroundStyle(.ink)
            SmallPrint(
                "Posted signs and official notices always come first. Tell someone where you hike and when you’ll be back."
            )
        }
        .onMap(MapScene())
        .animation(.easeOut(duration: 0.2), value: tried == nil)
    }

    private func tryOne() async {
        isTrying = true
        defer { isTrying = false }
        let result = await Announcer.tryOne()
        (tried, mayNotify) = (result.band, result.mayNotify)
        AccessibilityNotification.Announcement("\(result.band.title). \(result.band.line ?? "")").post()
        try? await Task.sleep(for: .seconds(6))
        tried = nil
    }
}

/// As the band looks during a hike.
private struct TriedBand: View {
    let text: BandText

    var body: some View {
        HStack(spacing: 14) {
            if let sign = text.sign {
                sign.image.frame(width: 60, height: 60).rotationEffect(.degrees(text.turn)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(text.title).font(.figure)
                if let line = text.line { Text(line).font(.line) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .foregroundStyle(text.tone.words)
        .background(text.tone.ground, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tried")
    }
}
