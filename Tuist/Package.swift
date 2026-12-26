// swift-tools-version: 6.2
import PackageDescription

#if TUIST
    import struct ProjectDescription.PackageSettings

    let packageSettings = PackageSettings(
        productTypes: [:], baseSettings: .settings(base: ["CODE_SIGNING_ALLOWED": "NO"]))
#endif

let package = Package(
    name: "TrailGoodDependencies",
    dependencies: [
        .package(path: "../Packages/TrailKit"),
        .package(url: "https://github.com/maplibre/maplibre-gl-native-distribution", exact: "7.1.0"),
    ]
)
