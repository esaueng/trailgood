#if DEBUG
    import Foundation
    import TrailKit

    /// The trails and maps that a UI test brings along, so that it never needs a connection. Not in the app that people get.
    struct TestLibrary {
        /// Where new files come from. The one named `offline` or `cellular` says what connection there is.
        let folder: URL
        let library: Library
        /// The regions whose maps are on this iPhone from the start.
        private let maps: [Region.ID]
        /// A route that was opened from another app.
        let route: URL?

        /// Nil when the app wasn't started by a test.
        init?() {
            let given = ProcessInfo.processInfo.environment
            guard let folder = given["TRAILS_FROM"], let root = given["TRAILS_ROOT"],
                let key = given["TRAILS_KEY"].flatMap({ SigningKey(id: "test", base64: $0) })
            else { return nil }
            self.folder = URL(filePath: folder, directoryHint: .isDirectory)
            maps = given["TRAILS_MAPS"]?.split(separator: " ").map(String.init) ?? []
            route = given["TRAILS_ROUTE"].map { URL(filePath: $0) }
            library = Library.forTests(
                root: URL(filePath: root, directoryHint: .isDirectory),
                bundle: URL(filePath: given["TRAILS_IN_APP"] ?? folder, directoryHint: .isDirectory), from: self.folder,
                key: key, pause: .milliseconds(given["TRAILS_PAUSE"].flatMap(Int.init) ?? 0))
        }

        func putMaps() async {
            for map in maps { try? await library.putMap(of: map, from: folder) }
        }
    }
#endif
