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
            bundle: Bundle.main.url(forResource: "Trails", withExtension: nil))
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
                bundle: URL(filePath: app, directoryHint: .isDirectory), key: key)
        }
    #endif
}
