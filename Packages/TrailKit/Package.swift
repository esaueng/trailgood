// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TrailKit",
    platforms: [.iOS("26.0"), .watchOS("26.0"), .macOS(.v15)],
    products: [.library(name: "TrailKit", targets: ["TrailKit"])],
    dependencies: [.package(path: "../../Vendor/madegood/packages/WaterKit")],
    targets: [
        .target(name: "TrailKit", dependencies: ["WaterKit"]),
        .testTarget(name: "TrailKitTests", dependencies: ["TrailKit"], exclude: ["Map/Fixtures", "Weather/Fixtures"]),
    ],
    swiftLanguageModes: [.v6]
)
