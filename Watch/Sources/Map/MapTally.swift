#if DEBUG
    import Synchronization

    /// How often the full map did what takes long, for the tests that count it. A time would say nothing: a simulator is as fast
    /// as its Mac.
    enum MapTally {
        enum Work: CaseIterable {
            /// Everything around the map was looked at again.
            case screen
            /// The card was laid out.
            case card
            /// The lines over the map were drawn.
            case lines
            /// So they were, but on the main thread, where a frame waits for it.
            case linesOnMain
        }

        private static let counts = Mutex<[Work: Int]>([:])

        static func count(_ work: Work) { counts.withLock { $0[work, default: 0] += 1 } }
        /// Since the last time.
        static func take() -> [Work: Int] {
            counts.withLock {
                defer { $0 = [:] }
                return $0
            }
        }
    }
#endif
