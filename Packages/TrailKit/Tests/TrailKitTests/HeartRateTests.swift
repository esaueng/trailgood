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

    /// All from the watch, unless said otherwise.
    private func from(_ source: String, isTyped: Bool = false, _ rates: [HeartRate]) -> [HeartRecord] {
        rates.map { HeartRecord(rate: $0, source: source, isFromWatch: source == "watch", isTyped: isTyped) }
    }

    private func find(_ rates: [HeartRate], _ hike: HikeRecording) -> HeartReview.Finding {
        HeartReview.find(in: from("watch", rates), of: hike)
    }

    private func review(_ rates: [HeartRate], _ hike: HikeRecording) -> HeartReview? {
        review(from("watch", rates), hike)
    }

    private func review(_ records: [HeartRecord], _ hike: HikeRecording) -> HeartReview? {
        if case .review(let review) = HeartReview.find(in: records.shuffled(), of: hike) { review } else { nil }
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

    // MARK: The last minute

    /// What is measured right at the end is no minute of its own.
    @Test func theEndIsNoMinuteOfItsOwn() throws {
        // 5 minutes, and nothing in the last of them but its end.
        let four = rates(stride(from: 0, through: 239, by: 1))
        #expect(find(four, hike(300)) == .tooFew)
        let review = try #require(review(four + rates(stride(from: 300, through: 300, by: 1)), hike(300)))
        #expect(review.measured == 300)
        // The same after the 4 minutes that the hike took: they stay 4.
        #expect(find(rates(stride(from: 0, through: 240, by: 1)), hike(240)) == .tooFew)
        // Nor do 4 minutes and a second pass for 5.
        #expect(find(rates(stride(from: 0, through: 241, by: 1)), hike(241)) == .tooFew)
    }

    @Test func oneAtTheEndHardlyMovesTheAverage() throws {
        let all = rates(stride(from: 0, through: 599, by: 1)) { _ in 100 } + [HeartRate(beats: 190, at: 10_600)]
        // One of 61 in the last minute.
        let whole = try #require(review(all, hike(600)))
        #expect(abs(whole.average - 100 - 90 / 61 / 10) < 0.001 && whole.measured == 600)
        // Half a second more than 10 minutes, all of it at 190.
        let more = try #require(review(all, hike(600.5)))
        #expect(abs(more.average - (100 * 600 + 190 * 0.5) / 600.5) < 0.001 && more.measured == 600.5)
        #expect(whole.highest == .init(time: 600, beats: 190) && more.highest == whole.highest)
    }

    /// Minutes are those of hiking: one goes on after a break, and a break makes no short ones.
    @Test func aBreakMakesNoMinuteOfItsOwn() throws {
        // A break after 270 s, and the 30 s after it are the rest of the 5th minute.
        let hike1 = hike(900, breaks: [(270, 870)])
        #expect(hike1.duration(at: 10_900) == 300)
        let before = rates(stride(from: 0, through: 239, by: 1)) { _ in 100 }
        #expect(find(before, hike1) == .tooFew)
        let review1 = try #require(
            review(before + [250, 880].map { HeartRate(beats: $0 == 250 ? 100 : 150, at: 10_000 + $0) }, hike1))
        #expect(review1.measured == 300 && abs(review1.average - 105) < 0.001)
        // 5 short parts between breaks are 100 s of hiking, and not 5 minutes.
        let parts = hike(1000, breaks: [(20, 200), (220, 400), (420, 600), (620, 800), (820, 1000)])
        #expect(find(rates(stride(from: 0, through: 1000, by: 1)), parts) == .tooFew)
    }

    /// The hike ended in a break, so its end belongs to that.
    @Test func theEndOfABreakIsNotMeasured() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 10_000)
        hike.pause(at: 10_600)
        hike.end(.init(at: 11_200, distance: 1000))
        let all = rates(stride(from: 0, through: 599, by: 5)) + [HeartRate(beats: 190, at: 11_200)]
        #expect(try #require(review(all, hike)).highest.beats == 110)
    }

    // MARK: Several devices

    /// The watch measures every 5 seconds, and something else every second. Both all along.
    @Test func oneThatMeasuresMoreOftenDoesNotOutweighTheWatch() throws {
        let watch = from("watch", rates(stride(from: 0, through: 1800, by: 5)) { _ in 100 })
        let strap = from("strap", rates(stride(from: 0, through: 1800, by: 1)) { _ in 140 })
        let review = try #require(review(watch + strap, hike(1800)))
        #expect(review.average == 100 && review.highest.beats == 100 && review.lowest == 100)
        #expect(review.lines.joined().allSatisfy { $0.beats == 100 })
    }

    /// The one with more of the hike, also when that isn't the watch, and none of the other.
    @Test func theOneWithMoreOfTheHikeIsTaken() throws {
        let watch = from("watch", rates(stride(from: 0, through: 1000, by: 5)) { _ in 100 })
        let strap = from("strap", rates(stride(from: 0, through: 1800, by: 30)) { _ in 140 })
        let review = try #require(review(watch + strap, hike(1800)))
        #expect(review.average == 140 && review.lowest == 140 && !review.isPartial)
    }

    /// They aren't put together, and it isn't said to be the whole hike.
    @Test func twoThatHaveOneHalfEach() throws {
        let watch = from("watch", rates(stride(from: 0, through: 1799, by: 5)) { _ in 100 })
        let strap = from("strap", rates(stride(from: 1800, through: 3600, by: 1)) { _ in 140 })
        let review = try #require(review(watch + strap, hike(3600)))
        #expect(review.average == 100 && review.highest.beats == 100)
        #expect(review.isPartial && review.measured == 1800)
        #expect(review.lines.count == 1 && review.lines.joined().allSatisfy { $0.time < 1800 })
        // Neither has a quarter of a longer one, though together they would.
        #expect(HeartReview.find(in: watch + strap, of: hike(7500)) == .tooFew)
    }

    /// The hike took a hair less than 6 minutes. The watch has 4 of them and the last one, so a hair less than 5 minutes, and something
    /// else has 5 whole ones. To a page both are 5.
    @Test func aHairDoesNotHideWhatThereIs() throws {
        let hike = hike(359.9995)
        let watch = from("watch", rates(stride(from: 0, through: 239, by: 5)) + [HeartRate(beats: 110, at: 10_330)])
        let strap = from("strap", rates(stride(from: 0, through: 299, by: 1)) { _ in 140 })
        #expect(try #require(review(strap, hike)).average == 140)
        #expect(try #require(review(watch + strap, hike)).highest.beats == 110)
        // Half a second is more than that, so the strap has more of the hike.
        let shorter = self.hike(359.5)
        #expect(HeartReview.find(in: watch, of: shorter) == .tooFew)
        #expect(try #require(review(watch + strap, shorter)).average == 140)
    }

    /// Without a watch it is always the same one.
    @Test func itDoesNotChangeFromTimeToTime() {
        let all = ["a", "b", "c"].enumerated().flatMap { i, name in
            from(name, rates(stride(from: 0, through: 900, by: 5)) { _ in 100 + Double(i) })
        }
        #expect(Set((0..<20).map { _ in review(all, hike(900))?.average }).count == 1)
    }

    @Test func whatWasTypedInDoesNotCount() throws {
        let typed = from("watch", isTyped: true, rates(stride(from: 0, through: 1800, by: 1)) { _ in 60 })
        let watch = from("watch", rates(stride(from: 0, through: 1800, by: 5)) { _ in 100 })
        let review = try #require(review(typed + watch, hike(1800)))
        #expect(review.average == 100 && review.lowest == 100)
        // Apple Health shows some, so it isn't said that there are none.
        #expect(HeartReview.find(in: typed, of: hike(1800)) == .tooFew)
    }

    // MARK: Too few

    @Test func tooFewSayNothing() {
        let long = hike(7200)
        #expect(find([], long) == .nothing)
        #expect(find(rates(stride(from: 8000, through: 9000, by: 5)), long) == .nothing)
        // One every 5 minutes, as without a workout.
        #expect(find(rates(stride(from: 0, through: 7200, by: 300)), long) == .tooFew)
        // Many, but all in the first 4 minutes, or in less than a quarter of it.
        #expect(find(rates(stride(from: 0, through: 239, by: 1)), hike(600)) == .tooFew)
        #expect(find(rates(stride(from: 0, through: 1799, by: 5)), hike(7300)) == .tooFew)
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
        #expect(find(all, HikeRecording(hike: testHike(), startedAt: 10_000)) == .nothing)
        // The clock was set back.
        #expect(find(all, hike(-500)) == .nothing)
    }
}
