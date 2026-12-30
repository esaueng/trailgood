import Foundation
import TrailKit

extension Library {
    /// The trails of all Michigan in the watch app, and newer ones from the iPhone.
    static var ofTheApp: Library {
        #if DEBUG
            if let library = ofATest { return library }
        #endif
        return onWatch(
            root: URL.applicationSupportDirectory.appending(path: "Trails", directoryHint: .isDirectory),
            bundle: Bundle.main.url(forResource: "Trails", withExtension: nil), notes: .ofTheApp)
    }

    #if DEBUG
        /// The trails that a UI test brings along. watchOS starts the app again without them when it was killed.
        private static var ofATest: Library? {
            let given = ProcessInfo.processInfo.environment
            guard let app = given["TRAILS_IN_APP"], let root = given["TRAILS_ROOT"],
                let key = given["TRAILS_KEY"].flatMap({ SigningKey(id: "test", base64: $0) })
            else { return nil }
            return onWatch(
                root: URL(filePath: root, directoryHint: .isDirectory),
                bundle: URL(filePath: app, directoryHint: .isDirectory), notes: .ofTheApp, key: key)
        }

        /// With `TRAILS_SENT` the published trails of a UI test come in a file from its iPhone. As with the system the file is
        /// there again each time the app opens, until it was taken in once.
        static var sentByATest: (file: URL, metadata: [String: Any])? {
            let given = ProcessInfo.processInfo.environment
            guard given["TRAILS_SENT"] != nil, let from = given["TRAILS_FROM"], let root = given["TRAILS_ROOT"],
                let key = given["TRAILS_KEY"].flatMap({ SigningKey(id: "test", base64: $0) })
            else { return nil }
            let folder = URL(filePath: root + "-sent", directoryHint: .isDirectory)
            let (file, number) = (folder.appending(path: "a.parcel"), folder.appending(path: "number"))
            if !FileManager.default.fileExists(atPath: folder.path) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let edition = try? writeParcel(
                    of: URL(filePath: from, directoryHint: .isDirectory), key: key, to: file)
                try? "\(edition ?? 0)".write(to: number, atomically: true, encoding: .utf8)
            }
            guard FileManager.default.fileExists(atPath: file.path),
                let edition = try? String(contentsOf: number, encoding: .utf8)
            else { return nil }
            return (file, [HikeLink.edition: edition])
        }
    #endif
}

extension StepNotes {
    /// Made once, when the app opens: it finds out then what has stopped the app the last time.
    static let ofTheApp: StepNotes = {
        let info = Bundle.main.infoDictionary ?? [:]
        let build = ["CFBundleShortVersionString", "CFBundleVersion"].map { info[$0] as? String ?? "" }
        var folder = URL.applicationSupportDirectory.appending(path: "Steps", directoryHint: .isDirectory)
        #if DEBUG
            // Each UI test has its own.
            if let root = ProcessInfo.processInfo.environment["TRAILS_ROOT"] {
                folder = URL(filePath: root + "-steps", directoryHint: .isDirectory)
            }
        #endif
        return StepNotes(folder: folder, build: build.joined(separator: "-"))
    }()
}
