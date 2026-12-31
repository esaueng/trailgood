#if DEBUG
    import SwiftUI

    /// How often a list did what takes long, for the tests that count it, as `MapTally` does for the full map. A screen counts in the
    /// one that it was given: next to a test the app shows a screen of its own.
    @MainActor
    final class ListTally {
        enum Work: CaseIterable {
            /// All of the first list was looked at again.
            case list
            /// Words were laid out in one size after the other to find the largest with room.
            case tries
        }

        private var counts: [Work: Int] = [:]

        func count(_ work: Work) { counts[work, default: 0] += 1 }
        /// Since the last time.
        func take() -> [Work: Int] {
            defer { counts = [:] }
            return counts
        }
    }

    extension EnvironmentValues {
        @Entry var tally: ListTally?
    }
#endif
