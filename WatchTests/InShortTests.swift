import SwiftUI
import Testing
import TrailKit

@testable import TrailGoodWatch

/// What the watch says in fewer letters than the phone.
@MainActor
struct InShortTests {
    @Test func aTimeIsStillAnEstimate() {
        #expect("About 1¾\u{00A0}hours · 3.6\u{00A0}mi".inShort == "~1¾\u{00A0}h · 3.6\u{00A0}mi")
        #expect("About 1\u{00A0}hour · 2.0\u{00A0}mi".inShort == "~1\u{00A0}h · 2.0\u{00A0}mi")
        #expect("left, about 50\u{00A0}min on level ground".inShort == "left · ~50\u{00A0}min on level ground")
        #expect("81.4\u{00A0}mi of trails".inShort == "81.4\u{00A0}mi of trails")
    }

    /// The same words everywhere: nothing of a trail's length is lost, and "about" is always there in one way or the other.
    @Test func noLengthLosesAnything() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        for hike in edition.hikes {
            let long = hike.lengthLine(for: .rule)
            let short = long.inShort
            #expect(short.count <= long.count && short.contains("~") == long.contains("About"))
            #expect(!short.contains("hour"), "\(short)")
        }
    }
}
