import SwiftUI
import TrailKit

struct AboutView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model

    var body: some View {
        SheetPage {
            SettingsTitle(title: "About and sources")
        } content: {
            SettingsList {
                FactLine(
                    "Trails", edition.hikes.count.formatted(),
                    "In all of Michigan, put together on \(Units.day(edition.published)).")
                FactLine("Closures", nil, "Read on \(Units.day(edition.closuresRead)).")
                if let made = model.forecasts.weather?.forecastMade {
                    FactLine("Weather", nil, "Forecast from \(Units.hour(made, seenAt: .now)).")
                }
            }
            .padding(.top, 12)
            VStack(alignment: .leading, spacing: 8) { LookAgain() }.padding(.top, 12)
            SmallPrint(
                "TrailGood looks for newer trails and closures when you open it, never during a hike. Trails change and close. Posted signs and official notices always come first."
            )
            SmallPrint("Climbs are estimated from height data, and for most trail systems they are not known.")
            GroupName("Sources")
            SettingsList {
                source("Trails and closures", edition.attribution)
                source("Map", "© OpenStreetMap contributors, under the Open Database License 1.0. Made with Protomaps.")
                source("Heights, hills and height lines", "© Mapterhorn. mapterhorn.com/attribution")
                source("Weather", "\(WeatherReport.credit). The alerts are the words of the National Weather Service.")
                source("Outlines of the regions", "Made from the county outlines of the U.S. Census Bureau.")
            }
            GroupName("TrailGood")
            SettingsList {
                FactLine("Version", Self.version)
                PageLine("Licenses and thanks", page: .licenses)
                AwayLine(
                    "Source code", "TrailGood is open source. Opens on github.com.",
                    to: "https://github.com/esaueng/trailgood")
            }
        }
        .onMap(MapScene())
    }

    private func source(_ name: String, _ text: String) -> some View {
        FactLine(name, nil, text).textSelection(.enabled)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Not known"
        return (info?["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
    }
}

/// What TrailGood is built with, each with its license in full.
struct LicensesView: View {
    @State private var texts: [String: String] = [:]

    private static let parts = [
        ("MadeGood", "Copyright 2026 The MadeGood Authors. Apache License 2.0.", "LICENSE"),
        ("MapLibre Native", "Draws the map. BSD 2-Clause License.", "MapLibre.txt"),
        (
            "National Park",
            "The letters. Copyright 2025 The National Park Project Authors. SIL Open Font License 1.1.",
            "OFL.txt"
        ),
        ("Noto Sans", "The names on the map. SIL Open Font License 1.1.", "MapAssets/fonts/OFL.txt"),
    ]

    var body: some View {
        SheetPage {
            PageTitle(title: "Licenses and thanks")
        } content: {
            Text("Thank you to everyone who makes these, and to everyone who maps Michigan’s trails.")
                .foregroundStyle(.ink).padding(.top, 10)
            ForEach(Self.parts, id: \.0) { name, text, file in
                GroupName(name)
                Text(text).foregroundStyle(.ink)
                if let license = texts[file] {
                    Text(license).font(.footnote).foregroundStyle(.soft).textSelection(.enabled).padding(.top, 8)
                } else {
                    Button("Show the license") { texts[file] = Self.read(file) }.buttonStyle(ChipButton())
                        .accessibilityLabel("Show the license of \(name)").padding(.top, 8)
                }
            }
            GroupName("Names of others")
            Text(
                "Apple, Apple Watch and iPhone are trademarks of Apple Inc., registered in the U.S. and other countries and regions. Apple Health is a trademark and App Store a service mark of Apple Inc. OpenStreetMap is a trademark of the OpenStreetMap Foundation."
            )
            .foregroundStyle(.ink)
            Text("TrailGood is independent: neither they nor the agencies whose data it uses run or endorse it.")
                .foregroundStyle(.ink).padding(.top, 8)
        }
        .onMap(MapScene())
    }

    private static func read(_ file: String) -> String {
        Bundle.main.resourceURL.flatMap { try? String(contentsOf: $0.appending(path: file), encoding: .utf8) }
            ?? "The text isn’t here. It is on the website of its makers."
    }
}
