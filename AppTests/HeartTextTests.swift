import Testing

@testable import TrailKit

/// What both apps say about the heart rate during a hike.
struct HeartTextTests {
    @Test func aNumberWithItsUnit() {
        let text = HeartText(.init(beats: 127.6, at: 1000), at: 1010)
        #expect(text.number == "128" && text.spoken == "Heart rate, 128 beats a minute")
    }

    @Test func anOldOneIsNotShown() {
        let heart = HeartRate(beats: 128, at: 1000)
        #expect(HeartText(heart, at: 1060).number == "128")
        #expect(HeartText(nil, at: 1000).number == "–" && HeartText(nil, at: 1000).spoken == "Heart rate not known now")
        // Nor one from after the clock was set back.
        for now in [1061.0, 939, 5000] {
            let text = HeartText(heart, at: now)
            #expect(text.number == "–" && !text.spoken.contains("128"))
        }
    }
}
