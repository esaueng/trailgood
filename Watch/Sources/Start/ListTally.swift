#if DEBUG
    import Synchronization

    /// How often a list did what takes long, for the tests that count it. The same as `MapTally` for the full map.
    enum ListTally {
        enum Work: CaseIterable {
            /// All of the first list was looked at again.
            case list
            /// Words were laid out in one size after the other to find the largest with room.
            case tries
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
