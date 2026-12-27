import ProjectDescription

let project = Project(
    name: "TrailGood",
    options: .options(automaticSchemesOptions: .enabled(), developmentRegion: "en"),
    settings: .settings(
        base: ["SWIFT_VERSION": "6.0"],
        configurations: [
            .debug(name: .debug, xcconfig: "Config/TrailGood.xcconfig"),
            .release(name: .release, xcconfig: "Config/TrailGood.xcconfig"),
        ]),
    targets: [
        .target(
            name: "TrailGood",
            destinations: [.iPhone],
            product: .app,
            bundleId: "$(BUNDLE_ID_PREFIX)",
            deploymentTargets: .iOS("26.0"),
            infoPlist: .extendingDefault(with: [
                "CFBundleDisplayName": "TrailGood",
                "CFBundleShortVersionString": "$(MARKETING_VERSION)",
                "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
                "NSLocationWhenInUseUsageDescription":
                    "TrailGood shows where you are on the trail and records your hike, including with the screen off. Your hikes are kept on this iPhone and in its backups. TrailGood never sends them anywhere.",
                "UIBackgroundModes": ["location"],
                "UILaunchScreen": [:],
                "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
                "ITSAppUsesNonExemptEncryption": false,
            ]),
            sources: ["App/Sources/**"],
            resources: [
                "App/Resources/Assets.xcassets",
                .folderReference(path: "App/Resources/MapAssets"),
                "Pack/northeast-michigan.zip",
            ],
            dependencies: [.external(name: "TrailKit"), .external(name: "MapLibre")]),
        .target(
            name: "TrailGoodUITests",
            destinations: [.iPhone],
            product: .uiTests,
            bundleId: "$(BUNDLE_ID_PREFIX).uitests",
            deploymentTargets: .iOS("26.0"),
            sources: ["UITests/**"],
            dependencies: [.target(name: "TrailGood")]),
    ]
)
