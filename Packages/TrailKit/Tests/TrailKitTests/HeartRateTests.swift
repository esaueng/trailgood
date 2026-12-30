import Foundation
import Testing

@testable import TrailKit

struct HeartRateTests {
    @Test func anOldOneIsNotTheHeartRateNow() {
        let heart = HeartRate(beats: 120, at: 1000)
        #expect(heart.isCurrent(at: 1000) && heart.isCurrent(at: 1060))
        #expect(!heart.isCurrent(at: 1061))
        // The clocks of the two devices are hardly ever the same, but one that is far ahead would never get old.
        #expect(heart.isCurrent(at: 990) && !heart.isCurrent(at: 900))
    }
}

/// What a page says of the heart rate during a finished hike.
struct HeartReviewTests {
    /// - Parameter breaks: From and to, s after the start.
    private func hike(_ seconds: Double, breaks: [(Double, Double)] = []) -> HikeRecording {
        var hike = HikeRecording(hike: testHike(), startedAt: 10_000)
        for (from, to) in breaks {
            hike.pause(at: 10_000 + from)
            hike.goOn(at: 10_000 + to)
        }
        hike.end(.init(at: 10_000 + seconds, distance: 1000))
        return hike
    }

    private func rates(_ times: StrideThrough<Double>, _ beats: (Double) -> Double = { _ in 110 }) -> [HeartRate] {
        times.map { HeartRate(beats: beats($0), at: 10_000 + $0) }
    }

    private func review(_ rates: [HeartRate], _ hike: HikeRecording) -> HeartReview? {
        if case .review(let review) = HeartReview.find(in: rates, of: hike) { review } else { nil }
    }

    @Test func saysTheAverageAndTheHighest() throws {
        // Every 5 seconds for half an hour, from 100 up to 160.
        let all = rates(stride(from: 0, through: 1800, by: 5)) { 100 + $0 / 30 }
        let review = try #require(review(all.shuffled(), hike(1800)))
        #expect(abs(review.average - 130) < 1.5)
        #expect(review.highest == .init(time: 1800, beats: 160) && review.lowest == 100)
        #expect(review.duration == 1800 && review.measured == 1800 && !review.isPartial)
        #expect(review.lines.count == 1)
        let line = try #require(review.lines.first)
        #expect(line.contains(review.highest))
        #expect(zip(line, line.dropFirst()).allSatisfy { $0.time <= $1.time })
        #expect(line.allSatisfy { (100...160).contains($0.beats) })
    }

    @Test func leavesOutWhatIsNotTheHike() throws {
        // Before it, in the break, after it, and what can't be one.
        var all = rates(stride(from: 0, through: 600, by: 10)) + rates(stride(from: 1200, through: 1800, by: 10))
        all += [-1, 601, 900, 1199, 1801].map { HeartRate(beats: 190, at: 10_000 + $0) }
        all += [.nan, .infinity, 0, -5].map { HeartRate(beats: $0, at: 10_100) }
        let review = try #require(review(all, hike(1800, breaks: [(600.5, 1200)])))
        #expect(review.highest.beats == 110 && review.average == 110)
        #expect(abs(review.duration - 1200.5) < 0.001)
        // The time in the break is left out of the chart, too.
        #expect(review.lines.count == 1 && review.lines.joined().allSatisfy { $0.time <= review.duration })
    }

    /// A part that was measured more often doesn't count more.
    @Test func everyMinuteCountsTheSame() throws {
        let all =
            rates(stride(from: 0, through: 599, by: 1)) { _ in 100 }
            + rates(stride(from: 600, through: 1199, by: 60)) { _ in 140 }
        #expect(try abs(#require(review(all, hike(1200))).average - 120) < 0.001)
    }

    @Test func tooFewSayNothing() {
        let long = hike(7200)
        #expect(HeartReview.find(in: [], of: long) == .nothing)
        #expect(HeartReview.find(in: rates(stride(from: 8000, through: 9000, by: 5)), of: long) == .nothing)
        // One every 5 minutes, as without a workout.
        #expect(HeartReview.find(in: rates(stride(from: 0, through: 7200, by: 300)), of: long) == .tooFew)
        // Many, but all in the first 4 minutes, or in less than a quarter of it.
        #expect(HeartReview.find(in: rates(stride(from: 0, through: 239, by: 1)), of: hike(600)) == .tooFew)
        #expect(HeartReview.find(in: rates(stride(from: 0, through: 1799, by: 5)), of: hike(7300)) == .tooFew)
        #expect(review(rates(stride(from: 0, through: 1799, by: 5)), long)?.isPartial == true)
    }

    @Test func aGapStaysAGap() throws {
        let all = rates(stride(from: 0, through: 1200, by: 5)) + rates(stride(from: 2400, through: 3600, by: 5))
        let review = try #require(review(all, hike(3600)))
        #expect(review.lines.count == 2 && review.isPartial)
        #expect(review.lines.first?.last.map { $0.time <= 1200 } == true)
        #expect(review.lines.last?.first.map { $0.time >= 2400 } == true)
    }

    @Test func aLongDayHasAChartThatCanBeDrawn() throws {
        let all = rates(stride(from: 0, through: 50_000, by: 5)) { 100 + $0.truncatingRemainder(dividingBy: 50) }
        #expect(try #require(review(all, hike(50_000))).lines.joined().count <= 123)
    }

    @Test func aHikeWithoutATimeHasNone() {
        let all = rates(stride(from: 0, through: 1200, by: 5))
        #expect(HeartReview.find(in: all, of: HikeRecording(hike: testHike(), startedAt: 10_000)) == .nothing)
        // The clock was set back.
        #expect(HeartReview.find(in: all, of: hike(-500)) == .nothing)
    }
}
