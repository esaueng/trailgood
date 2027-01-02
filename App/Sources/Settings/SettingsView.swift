import SwiftUI
import TrailKit

/// Light or dark, whatever the phone does.
enum Colors: String, CaseIterable {
    static let key = "colors"

    case phone, light, dark

    var name: String {
        switch self {
        case .phone: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// What was chosen in Settings.
    static var current: Colors { UserDefaults.standard.string(forKey: key).flatMap(Colors.init) ?? .phone }

    /// Nil when the phone decides.
    var isDark: Bool? { self == .phone ? nil : self == .dark }

    /// For the whole app. `preferredColorScheme` would leave out open sheets.
    @MainActor func use() {
        let style: UIUserInterfaceStyle =
            switch self {
            case .phone: .unspecified
            case .light: .light
            case .dark: .dark
            }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}

/// Everything starts out right, so it is one page, with a line for each thing that says how it is now.
struct SettingsView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @AppStorage(Colors.key) private var colors = Colors.phone

    var body: some View {
        SheetPage {
            PageTitle(title: "Settings")
        } content: {
            GroupName("Hiking").padding(.top, -12)
            SettingsList {
                PageLine("Your pace", Units.speed(model.paces.pace.level), sign: "stopwatch", page: .pace)
                PageLine("Units", Units.choice.value.summary, sign: "ruler", page: .units)
                PageLine(
                    "Warnings and safety", WarningChoices.choice.value.summary, sign: "exclamationmark.triangle",
                    page: .warnings)
            }
            GroupName("Map and screen")
            SettingsList {
                VStack(alignment: .leading, spacing: 10) {
                    LineFace(sign: "circle.lefthalf.filled", name: "Colors")
                        // Not a button that makes one thing of it: iOS 26 reads the sign out here, hidden or not.
                        .accessibilityElement(children: .ignore).accessibilityLabel("Colors")
                        .accessibilityAddTraits(.isStaticText)
                    Segments(
                        name: "Colors", choices: Colors.allCases.map { ($0, $0.name) }, chosen: $colors, isInList: true)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                PageLine("Kind of map", MapKind.choice.value.name, sign: "square.3.layers.3d", page: .kinds, at: .half)
                PageLine("Maps on this iPhone", mapsText, sign: "map", page: .maps(nil), at: .low)
                if model.trailPhotos.isOffered {
                    SwitchLine(
                        TrailPhotoWords.title, TrailPhotoWords.about(model.trailPhotos.bytes), sign: "photo",
                        isOn: Binding {
                            TrailPhotos.areWanted.value
                        } set: {
                            TrailPhotos.areWanted.value = $0
                        })
                }
                SwitchLine(
                    "Turn the map with me",
                    "During a hike the way you walk is at the top. The compass on the map switches it too.",
                    sign: "location.north.line",
                    isOn: Binding {
                        MapModel.turnsWithMe.value
                    } set: {
                        MapModel.turnsWithMe.value = $0
                    })
                SwitchLine(
                    "Keep the screen on", "During a hike. Uses more battery.", sign: "sun.max",
                    isOn: Binding {
                        ScreenStaysOn.choice.value
                    } set: {
                        ScreenStaysOn.choice.value = $0
                    })
            }
            GroupName("Health and watch")
            SettingsList {
                if model.health.access != .unavailable {
                    PageLine(
                        "Apple Health", model.health.isOn || model.hearts.isOn ? "On" : "Off", sign: "heart",
                        page: .health)
                }
                PageLine("Apple Watch", WatchNow.read().name, sign: "applewatch", page: .watch)
            }
            GroupName("Privacy")
            SettingsList { PageLine("Your data", "On this iPhone", sign: "lock", page: .data) }
            GroupName("TrailGood")
            SettingsList {
                PageLine("Help", sign: "questionmark.circle", page: .help)
                PageLine("About and sources", sign: "info.circle", page: .about)
            }
        }
        .onMap(MapScene())
    }

    private var mapsText: String {
        model.maps.files.isEmpty ? "None yet" : Units.size(model.maps.bytesOnPhone)
    }
}

/// "Keep the screen on", from the start of a hike to its end.
struct ScreenStaysOn: ViewModifier {
    static let choice = Setting<Bool>("screenStaysOn") { false }

    let model: AppModel

    func body(content: Content) -> some View {
        content.onChange(of: Self.choice.value && model.session.map { !$0.recording.isPaused } == true, initial: true) {
            UIApplication.shared.isIdleTimerDisabled = $1
        }
    }
}
