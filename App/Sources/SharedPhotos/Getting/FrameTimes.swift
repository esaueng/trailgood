#if DEBUG
    import UIKit

    /// How long each picture on the screen took, for the tests that measure it. The map and the pages are both drawn on the main thread, so what
    /// keeps that busy is seen here. Each second has a line: how many there were, how many came late, and the longest wait, ms.
    @MainActor
    final class FrameTimes: NSObject {
        private static var running: FrameTimes?

        /// Only with a file to write to, in the environment variable `FRAMES_TO`.
        static func begin() {
            guard running == nil, let path = ProcessInfo.processInfo.environment["FRAMES_TO"] else { return }
            running = FrameTimes(URL(filePath: path))
        }

        private let file: URL
        private var (last, begun) = (0.0, 0.0)
        private var (count, late, longest) = (0, 0, 0.0)

        private init(_ file: URL) {
            self.file = file
            super.init()
            try? Data().write(to: file)
            CADisplayLink(target: self, selector: #selector(tick)).add(to: .main, forMode: .common)
        }

        @objc private func tick(_ link: CADisplayLink) {
            defer { last = link.timestamp }
            guard last > 0 else { return begun = link.timestamp }
            let wait = link.timestamp - last
            count += 1
            // One that was left out.
            if wait > link.duration * 1.5 { late += 1 }
            longest = max(longest, wait)
            guard link.timestamp - begun >= 1 else { return }
            let line = Data("\(count) \(late) \(Int(longest * 1000))\n".utf8)
            (begun, count, late, longest) = (link.timestamp, 0, 0, 0)
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        }
    }
#endif
