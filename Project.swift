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
                    "TrailGood shows the trails near you and where you are on the trail, and records your hike, including with the screen off. Your hikes are kept on this iPhone and in its backups, and in Apple Health if you turn that on. TrailGood itself never sends them anywhere.",
                "NSHealthUpdateUsageDescription":
                    "TrailGood saves each hike you finish as a workout, with its distance, time and route.",
                // Never shown, as nothing is asked for. The App Store wants it from every app that uses Apple Health.
                "NSHealthShareUsageDescription":
                    "TrailGood doesn’t read your health data. It only finds the hikes it saved itself.",
                "UIBackgroundModes": ["location"],
                // The color of the opening screen, so that nothing flashes before it.
                "UILaunchScreen": ["UIColorName": "Opening"],
                "UIAppFonts": ["NationalPark-SemiBold.ttf", "NationalPark-Bold.ttf", "NationalPark-ExtraBold.ttf"],
                "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
                "ITSAppUsesNonExemptEncryption": false,
                // Maps move as smoothly as the lists around them, up to 120 times a second.
                "CADisableMinimumFrameDurationOnPhone": true,
                // Opens routes from Files, Mail and other apps. iOS hands over a copy.
                "LSSupportsOpeningDocumentsInPlace": false,
                "CFBundleDocumentTypes": [
                    [
                        "CFBundleTypeName": "GPX", "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
                        "LSItemContentTypes": ["com.topografix.gpx"],
                    ]
                ],
                "UTImportedTypeDeclarations": [
                    [
                        "UTTypeIdentifier": "com.topografix.gpx", "UTTypeDescription": "GPX",
                        "UTTypeConformsTo": ["public.xml"],
                        "UTTypeTagSpecification": [
                            "public.filename-extension": ["gpx"], "public.mime-type": ["application/gpx+xml"],
                        ],
                    ]
                ],
            ]),
            sources: ["App/Sources/**"],
            resources: [
                "App/Resources/Assets.xcassets",
                "App/Resources/PrivacyInfo.xcprivacy",
                "App/Resources/Fonts/*.ttf",
                .folderReference(path: "App/Resources/MapAssets"),
                // From scripts/get-pack.sh.
                .folderReference(path: "Pack/Trails"),
            ],
            entitlements: .dictionary(["com.apple.developer.healthkit": true]),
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
