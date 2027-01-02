import ProjectDescription

let fonts: Plist.Value = ["NationalPark-SemiBold.ttf", "NationalPark-Bold.ttf", "NationalPark-ExtraBold.ttf"]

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
                    "TrailGood shows the trails near you and where you are on the trail, and records your hike, including with the screen off. Your hikes are kept on this iPhone and in its backups, and in Apple Health if you turn that on. During a hike your Apple Watch gets it too. TrailGood itself sends nothing of them anywhere else unless you tap Send.",
                "NSHealthUpdateUsageDescription":
                    "TrailGood saves each hike you finish as a workout, with its distance, time and route.",
                // Only asked for once the hiker wants to see it.
                "NSHealthShareUsageDescription":
                    "TrailGood shows your heart rate on the page of a finished hike. It reads only the heart rates from the time of that hike, each time it shows the page. It keeps none of them and gives them to nobody.",
                "UIBackgroundModes": ["location"],
                // The color of the opening screen, so that nothing flashes before it.
                "UILaunchScreen": ["UIColorName": "Opening"],
                "UIAppFonts": fonts,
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
            sources: ["App/Sources/**", "Shared/Sources/**"],
            resources: [
                "App/Resources/Assets.xcassets",
                "App/Resources/PrivacyInfo.xcprivacy",
                // From scripts/make-sounds.py.
                "App/Resources/Sounds/*.caf",
                "LICENSE",
                "Shared/Resources/Fonts/OFL.txt",
                "App/Resources/Licenses/MapLibre.txt",
                // From scripts/make-regions.py.
                "App/Resources/Regions/regions.geojson",
                "Shared/Resources/Signs.xcassets",
                "Shared/Resources/Fonts/*.ttf",
                .folderReference(path: "App/Resources/MapAssets"),
                // From scripts/get-pack.sh.
                .folderReference(path: "Pack/Trails"),
            ],
            entitlements: .dictionary([
                "com.apple.developer.healthkit": true,
                // Links to a trail open the app. iOS asks Apple's servers which links those are, not this app.
                "com.apple.developer.associated-domains": ["applinks:trailgood.app"],
                // Only for publishing a route.
                "com.apple.developer.applesignin": ["Default"],
            ]),
            dependencies: [
                .external(name: "TrailKit"), .external(name: "MapLibre"), .target(name: "TrailGoodWatch"),
            ]),
        .target(
            name: "TrailGoodWatch",
            destinations: [.appleWatch],
            product: .app,
            bundleId: "$(BUNDLE_ID_PREFIX).watchkitapp",
            deploymentTargets: .watchOS("26.0"),
            infoPlist: .extendingDefault(with: [
                "CFBundleDisplayName": "TrailGood",
                "CFBundleShortVersionString": "$(MARKETING_VERSION)",
                "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
                "WKApplication": true,
                "WKCompanionAppBundleIdentifier": "$(BUNDLE_ID_PREFIX)",
                // It works without the iPhone near, but its hikes end up there.
                "WKRunsIndependentlyOfCompanionApp": false,
                "WKBackgroundModes": ["workout-processing"],
                // Audio, as Apple asks for it when a workout taps the wrist with the screen off.
                "UIBackgroundModes": ["location", "audio"],
                "NSLocationWhenInUseUsageDescription":
                    "TrailGood shows the trails near you and where you are on the trail, and records your hike, including with the screen off. Your hikes go to your iPhone and are kept there and in its backups, and in Apple Health if you allow that. TrailGood sends nothing of them anywhere else unless you tap Send on your iPhone.",
                "NSHealthUpdateUsageDescription":
                    "TrailGood saves each hike you finish as a workout, with its time and route. The workout also lets it tap your wrist with the screen off.",
                "NSHealthShareUsageDescription":
                    "The workout of your hike only gets your heart rate and distance if TrailGood may read them on your watch. TrailGood shows your heart rate during the hike, here and on your iPhone. It keeps none of it and gives it to nobody.",
                "UIAppFonts": fonts,
                "ITSAppUsesNonExemptEncryption": false,
            ]),
            sources: ["Watch/Sources/**", "Shared/Sources/**"],
            resources: [
                "Watch/Resources/Assets.xcassets",
                "Watch/Resources/PrivacyInfo.xcprivacy",
                "Shared/Resources/Signs.xcassets",
                "Shared/Resources/Fonts/*.ttf",
                // The same trails, without the coarse map: the watch draws its own.
                .folderReference(path: "Pack/Watch/Trails"),
                // All of Michigan from far away. The regions from close up come from the iPhone.
                .folderReference(path: "Pack/Watch/Map"),
            ],
            entitlements: .dictionary(["com.apple.developer.healthkit": true]),
            scripts: [
                .post(
                    script: "\"$SRCROOT/scripts/check-watch-offline.sh\" \"$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH\"",
                    name: "Nothing that could use a connection",
                    inputPaths: [
                        "$(SRCROOT)/scripts/check-watch-offline.sh", "$(TARGET_BUILD_DIR)/$(EXECUTABLE_PATH)",
                        "$(TARGET_BUILD_DIR)/$(EXECUTABLE_FOLDER_PATH)/$(PRODUCT_NAME).debug.dylib",
                    ],
                    basedOnDependencyAnalysis: false)
            ],
            dependencies: [.external(name: "TrailKit")]),
        .target(
            name: "TrailGoodWatchTests",
            destinations: [.appleWatch],
            product: .unitTests,
            bundleId: "$(BUNDLE_ID_PREFIX).watchkitapp.tests",
            deploymentTargets: .watchOS("26.0"),
            sources: [
                "WatchTests/**", "AppTests/OneHikeTests.swift", "UITests/TestEdition.swift",
                "UITests/TestWeather.swift",
            ],
            dependencies: [.target(name: "TrailGoodWatch")]),
        .target(
            name: "TrailGoodWatchUITests",
            destinations: [.appleWatch],
            product: .uiTests,
            bundleId: "$(BUNDLE_ID_PREFIX).watchkitapp.uitests",
            deploymentTargets: .watchOS("26.0"),
            sources: [
                "WatchUITests/**", "UITests/Walking.swift", "UITests/TestEdition.swift", "UITests/TestWeather.swift",
            ],
            dependencies: [.target(name: "TrailGoodWatch")]),
        // What the iPhone app says and works out, without the app itself: that would ask for newer trails. So only the files in
        // it that show nothing.
        .target(
            name: "TrailGoodTests",
            destinations: [.iPhone],
            product: .unitTests,
            bundleId: "$(BUNDLE_ID_PREFIX).tests",
            deploymentTargets: .iOS("26.0"),
            sources: [
                "AppTests/**", "UITests/TestWeather.swift", "Shared/Sources/**", "App/Sources/Announcer.swift",
                "App/Sources/MapScale.swift", "App/Sources/Frame/MapSight.swift", "App/Sources/Forecasts.swift",
                "App/Sources/WeatherReport.swift",
                "App/Sources/RainPicture.swift", "App/Sources/DaylightText.swift", "App/Sources/HikeWords.swift",
                "App/Sources/Paces.swift", "App/Sources/RouteText.swift", "App/Sources/SmallSign.swift",
                "App/Sources/Maps.swift", "App/Sources/Regions/RegionOutlines.swift", "UITests/TestEdition.swift",
                "App/Sources/Regions/OfferWords.swift",
                "App/Sources/TrailsAround.swift", "App/Sources/MapStyle.swift", "App/Sources/WatchWire.swift",
                "App/Sources/ToWatch.swift", "App/Sources/TrailLook.swift", "App/Sources/TrailLines.swift",
                "App/Sources/Lookup.swift", "App/Sources/HeartRates.swift", "App/Sources/HeartWords.swift",
                "App/Sources/Photos/HikePhotos.swift", "App/Sources/Photos/PhotoWords.swift",
                "App/Sources/Sending/Sending.swift", "App/Sources/Settings/WatchMapWords.swift",
                "App/Sources/Publishing/HikerRoutes.swift", "App/Sources/Publishing/AppleSignIn.swift",
                "App/Sources/Publishing/PublishWords.swift",
                "App/Sources/SharedPhotos/Getting/TrailPhotos.swift",
                "App/Sources/SharedPhotos/Getting/TrailPhotoWords.swift",
                "App/Sources/SharedPhotos/Sending/PhotoSending.swift",
                "App/Sources/SharedPhotos/Sending/PhotosToSend.swift",
                "App/Sources/SharedPhotos/Sending/SentPhotoWords.swift",
            ],
            dependencies: [.external(name: "TrailKit")]),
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
