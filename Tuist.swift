import ProjectDescription

let tuist = Tuist(
    project: .tuist(
        // Every package is public. Without this SwiftPM can stop at a keychain prompt nobody sees.
        installOptions: .options(passthroughSwiftPackageManagerArguments: ["--disable-keychain"])))
