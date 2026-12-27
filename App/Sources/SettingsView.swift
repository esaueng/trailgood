import SwiftUI
import TrailKit

/// Light or dark, whatever the phone does.
enum Colors: String, CaseIterable {
    static let key = "colors"

    case phone, light, dark

    var name: String {
        switch self {
        case .phone: "Same as the iPhone"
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

struct SettingsView: View {
    let pack: OfflinePack
    @AppStorage(Colors.key) private var colors = Colors.phone

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings").font(.name).accessibilityAddTraits(.isHeader)
                Text("Colors").font(.heading).padding(.top, 6).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Colors.allCases, id: \.self) { choice in
                        if choice != .phone { Rectangle().fill(.rule).frame(height: 1) }
                        row(choice)
                    }
                }
                .background(.mist, in: .rect(cornerRadius: 18))
                Text("Light is easier to read in the sun, and dark is easier on your eyes at night.")
                    .foregroundStyle(.soft)
                HealthSection()
                about
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background(.paper)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func row(_ choice: Colors) -> some View {
        Button {
            colors = choice
        } label: {
            HStack {
                Text(choice.name)
                Spacer()
                if colors == choice { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.lake) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(colors == choice ? .isSelected : [])
    }

    @ViewBuilder private var about: some View {
        Text("About the data").font(.heading).padding(.top, 14).accessibilityAddTraits(.isHeader)
        Text("\(pack.hikes.count) trails in Northeast Michigan, put together on \(Units.day(pack.built)).")
        Text("Trails change and close. Posted signs and official notices come first.")
        Text(
            "Times are for an easy pace: two miles an hour, and half an hour more for every 1,000 feet up. Climbs are estimated from height data, and for most trail systems they are not known."
        )
        Text("Credits").font(.heading).padding(.top, 14).accessibilityAddTraits(.isHeader)
        Text(pack.attribution).font(.footnote).textSelection(.enabled)
    }
}
