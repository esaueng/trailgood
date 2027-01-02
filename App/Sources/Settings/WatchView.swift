import SwiftUI
import TrailKit
import WatchConnectivity

/// What iOS says about the watch now.
enum WatchNow: Equatable {
    case none, withoutApp
    /// The edition of the trails that is on it, nil until it has said so, and those that it couldn't open. It says nothing during
    /// a hike.
    case ready(edition: Int?, aside: Set<Int>)

    static func read() -> WatchNow {
        #if DEBUG
            // A simulator has no watch for a UI test.
            if UserDefaults.standard.bool(forKey: "hasWatch") { return .ready(edition: nil, aside: []) }
        #endif
        guard WCSession.isSupported() else { return .none }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { return .none }
        guard session.isWatchAppInstalled else { return .withoutApp }
        let said = session.receivedApplicationContext
        return .ready(
            edition: EditionWord(said)?.edition,
            aside: AsideWord(message: said[HikeLink.aside] as? [String: Any]).editions)
    }

    var name: String {
        switch self {
        case .none: "None"
        case .withoutApp: "Not installed"
        case .ready: "Installed"
        }
    }
}

struct WatchView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var watch = WatchNow.read()

    var body: some View {
        SheetPage {
            SettingsTitle(title: "Apple Watch")
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                switch watch {
                case .none: Text("There is no Apple Watch with this iPhone.").foregroundStyle(.ink)
                case .withoutApp:
                    Text("TrailGood isn’t on your Apple Watch. You can install it in the Watch app on this iPhone.")
                        .foregroundStyle(.ink)
                case .ready(let held, let aside):
                    SettingsList {
                        FactLine("TrailGood on your watch", "Installed")
                        FactLine(
                            "Trails and closures", trails(held),
                            aside.contains(edition.number)
                                ? "Your watch couldn’t open the newest ones. It goes on with those from before."
                                : "For all of Michigan. This iPhone hands them over.")
                        FactLine("Detailed maps", maps.value, maps.text)
                        SwitchLine(
                            "Keep detailed maps on my watch", maps.wish,
                            isOn: Binding {
                                ToWatch.wantsMaps.value
                            } set: {
                                model.toWatch.set(wantsMaps: $0)
                            })
                        FactLine("Favorites and routes", ownList, "So you can start one there without this iPhone.")
                        FactLine("Pace, units and warnings", "As here")
                    }
                    GroupName("Hike screen")
                    HikeScreenChoice()
                    SmallPrint("How your watch looks during a hike. Touch and hold it there to pick another one.")
                    GroupName("Action button")
                    SmallPrint(
                        "Only on Apple Watch Ultra. In Settings on the watch, open Action Button, choose Workout, and then TrailGood. When one hike begins where you stand, a press starts it. What there is to know or to ask comes first. When there are several, you pick one. During a hike a press shows the way back, if we know one."
                    )
                }
            }
            .padding(.top, 12)
            SmallPrint(
                "Start a hike on either one, and it is on both while they are near each other. You can also leave the iPhone in the car: the watch guides you, warns you with a tap and records by itself, and the hike comes to this iPhone later."
            )
            SmallPrint(
                "The watch app never connects to the internet. Open TrailGood on both to give it new trails and closures, and your latest routes."
            )
        }
        .onMap(MapScene())
        .onChange(of: phase) { watch = .read() }
        .onAppear { watch = .read() }
    }

    private var maps: WatchMapWords {
        let maps = model.toWatch.maps
        return WatchMapWords(
            maps.state, isOn: maps.isOn, pause: maps.pause, connection: model.maps.connection.kind)
    }

    private var ownList: String {
        switch model.hasWatchOwnList() {
        case true?: "As here"
        case false?: "Older than here"
        case nil: "Not known yet"
        }
    }

    private func trails(_ held: Int?) -> String {
        guard let held else { return "Not known yet" }
        return held >= edition.number ? "As here" : "Older than here"
    }
}
