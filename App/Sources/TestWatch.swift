#if DEBUG
    import Foundation
    import TrailKit

    /// Stands in for a watch in a UI test, as a simulator has none: in a folder of the test is what it says, and there comes what is sent to it.
    /// Not in the app that people get.
    ///
    /// ```
    /// word.json    what the watch app says about its maps, as in its context. Without it no newer app was opened there
    /// arrived/     the files, by what they were sent as
    /// ```
    @MainActor
    final class TestWatch: WatchFiles {
        static let inTheApp = ProcessInfo.processInfo.environment["WATCH_AT"].map {
            TestWatch(URL(filePath: $0, directoryHint: .isDirectory))
        }

        private let root: URL
        private weak var toWatch: ToWatch?
        private(set) var context: [String: Any] = [:]
        private var said = Data()

        private init(_ root: URL) { self.root = root }

        var folder: URL? {
            let folder = root.appending(path: "sender", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }

        /// Hears what the watch says from now on.
        func follow(_ toWatch: ToWatch) {
            self.toWatch = toWatch
            Task {
                while !Task.isCancelled {
                    let word = (try? Data(contentsOf: root.appending(path: "word.json"))) ?? Data()
                    if word != said {
                        said = word
                        context = [HikeLink.maps: (try? JSONSerialization.jsonObject(with: word)) ?? [:]]
                        await toWatch.look()
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }

        func send(_ file: URL, as kind: ToWatch.Kind, id: String) {
            let folder = root.appending(path: "arrived", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let hasFailed = (try? FileManager.default.copyItem(at: file, to: folder.appending(path: id))) == nil
            Task { await toWatch?.isDone(with: file, kind, hasFailed: hasFailed) }
        }

        func takeBack(_ kind: ToWatch.Kind, id: String?) {}
        func isSending(_ kind: ToWatch.Kind, id: String?) -> Bool { false }
    }
#endif
