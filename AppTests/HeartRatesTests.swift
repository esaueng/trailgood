import Foundation
import HealthKit
import Synchronization
import Testing

@testable import TrailKit

/// The heart rate of a finished hike: nothing is asked or read before the hiker wants that, and nothing is kept.
@MainActor
final class HeartRatesTests {
    /// Apple Health as far as this needs it.
    private final class Library: HeartLibrary {
        struct State {
            var mustAsk = true
            /// What the hiker does when Apple's question comes up.
            var answers = true
            var records: [HeartRecord]? = []
            var (asked, read) = (0, [ClosedRange<Double>]())
        }
        let state = Mutex(State())
        let isAvailable: Bool
        init(isAvailable: Bool = true) { self.isAvailable = isAvailable }

        func hasToAsk() async -> Bool { state.withLock { $0.mustAsk } }
        func ask() async throws {
            state.withLock {
                $0.asked += 1
                if $0.answers { $0.mustAsk = false }
            }
        }
        func records(from start: Double, to end: Double) async throws -> [HeartRecord] {
            try state.withLock {
                $0.read.append(start...end)
                guard let records = $0.records else { throw HealthObstacle.locked }
                return records
            }
        }
    }

    private let name = "heart-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let library = Library()

    init() throws { defaults = try #require(UserDefaults(suiteName: name)) }
    isolated deinit { defaults.removePersistentDomain(forName: name) }

    private func opened(_ library: Library? = nil) async -> HeartRates {
        let hearts = HeartRates(library ?? self.library, wish: Setting("showsHeartRate", in: defaults) { false })
        await hearts.look()
        return hearts
    }

    private static let hike: HikeRecording = {
        var hike = HikeRecording(hike: OneHikeTests.hike, startedAt: 1_000_000)
        hike.pause(at: 1_001_200)
        hike.goOn(at: 1_001_800)
        hike.end(HikeTracker.End(at: 1_003_600, distance: 3000), fixes: 100)
        return hike
    }()
    /// Every 5 s, and much higher in the break.
    private static let records = stride(from: 1_000_000.0, to: 1_003_600, by: 5).map {
        HeartRecord(
            rate: HeartRate(beats: (1_001_200..<1_001_800).contains($0) ? 190 : 120, at: $0), source: "watch",
            isFromWatch: true, isTyped: false)
    }

    @Test func nothingIsAskedOrReadUntilTheHikerWantsIt() async {
        let hearts = await opened()
        #expect(!hearts.isOn && hearts.isOffered)
        #expect(await hearts.find(for: Self.hike) == .finding(.nothing))
        #expect(library.state.withLock { $0.asked == 0 && $0.read.isEmpty })

        await hearts.turn(on: true)
        #expect(hearts.isOn && !hearts.isOffered && !hearts.gotNoAnswer)
        #expect(library.state.withLock { $0.asked == 1 && $0.read.isEmpty })
        // It is still wanted when the app is opened again.
        #expect(await opened().isOn)
        #expect(library.state.withLock { $0.asked } == 1)
    }

    @Test func turnedOffItIsGoneAndNotOfferedAgain() async {
        let hearts = await opened()
        await hearts.turn(on: true)
        await hearts.turn(on: false)
        #expect(!hearts.isOn && !hearts.isOffered)
        #expect(await hearts.find(for: Self.hike) == .finding(.nothing))
        #expect(library.state.withLock { $0.read.isEmpty })
        let again = await opened()
        #expect(!again.isOn && !again.isOffered)
        // Apple asks only once.
        await again.turn(on: true)
        #expect(again.isOn)
        #expect(library.state.withLock { $0.asked } == 1)
    }

    @Test func withoutAnAnswerItStaysOff() async {
        library.state.withLock { $0.answers = false }
        let hearts = await opened()
        await hearts.turn(on: true)
        #expect(!hearts.isOn && hearts.isOffered && hearts.gotNoAnswer)
        library.state.withLock { $0.answers = true }
        await hearts.turn(on: true)
        #expect(hearts.isOn && !hearts.gotNoAnswer)
    }

    /// On a new iPhone the wish comes out of the backup, and Apple's question hasn't come yet.
    @Test func aWishFromABackupReadsNothing() async {
        await opened().turn(on: true)
        library.state.withLock { $0.mustAsk = true }
        let hearts = await opened()
        #expect(!hearts.isOn && hearts.isOffered)
        #expect(await hearts.find(for: Self.hike) == .finding(.nothing))
        #expect(library.state.withLock { $0.read.isEmpty && $0.asked == 1 })
    }

    @Test func withoutAppleHealthThereIsNothing() async {
        let library = Library(isAvailable: false)
        let hearts = await opened(library)
        await hearts.turn(on: true)
        #expect(!hearts.isOn && !hearts.isOffered)
        #expect(library.state.withLock { $0.asked == 0 && $0.read.isEmpty })
    }

    @Test func readsOnlyTheTimeOfTheHikeAndEachTimeAnew() async throws {
        library.state.withLock { $0.records = Self.records }
        let hearts = await opened()
        await hearts.turn(on: true)
        guard case .finding(.review(let review)) = await hearts.find(for: Self.hike) else {
            Issue.record("No review")
            return
        }
        #expect(review.average == 120 && review.highest.beats == 120 && review.duration == 3000)
        library.state.withLock { $0.records = [] }
        #expect(await hearts.find(for: Self.hike) == .finding(.nothing))
        library.state.withLock { $0.records = nil }
        #expect(await hearts.find(for: Self.hike) == .unreadable)
        #expect(library.state.withLock { $0.read } == Array(repeating: 1_000_000...1_003_600, count: 3))
        // All that is left of it is the wish.
        let kept = defaults.persistentDomain(forName: name) ?? [:]
        #expect(kept.keys.sorted() == ["showsHeartRate"] && kept["showsHeartRate"] as? Data == Data("true".utf8))
    }

    /// Apple Health says so of each.
    @Test func knowsWhatWasTypedIn() {
        func record(_ metadata: [String: Any]?) -> HeartRecord {
            let quantity = HKQuantity(unit: .count().unitDivided(by: .minute()), doubleValue: 70)
            let sample = HKQuantitySample(
                type: HKQuantityType(.heartRate), quantity: quantity, start: .now, end: .now, metadata: metadata)
            return HeartRecord(HeartRate(beats: 70, at: 0), of: sample)
        }
        #expect(record([HKMetadataKeyWasUserEntered: true]).isTyped)
        #expect(!record([HKMetadataKeyWasUserEntered: false]).isTyped && !record(nil).isTyped)
        #expect(!HeartRecord(HeartRate(beats: 70, at: 0), of: nil).isTyped)
    }

    /// Another app on the watch can have more of them, but the watch itself was worn on this hike and has its workout.
    @Test func anAppOnTheWatchIsNotTheWatch() throws {
        #expect(HeartRecord.isWatch("com.apple.health.0A1B2C3D", on: "Watch7,5"))
        #expect(!HeartRecord.isWatch("com.example.pulse.watchkitapp", on: "Watch7,5"))
        #expect(!HeartRecord.isWatch("com.apple.Health", on: "iPhone17,1"))
        #expect(!HeartRecord.isWatch("", on: nil) && !HeartRecord.isWatch("com.apple.health.0A1B2C3D", on: nil))

        let app = "com.example.pulse.watchkitapp"
        let others = stride(from: 1_000_000.0, to: 1_003_600, by: 1).map {
            HeartRecord(
                rate: HeartRate(beats: 150, at: $0), source: app, isFromWatch: HeartRecord.isWatch(app, on: "Watch7,5"),
                isTyped: false)
        }
        guard case .review(let review) = HeartReview.find(in: others + Self.records, of: Self.hike) else {
            Issue.record("No review")
            return
        }
        #expect(review.average == 120 && review.highest.beats == 120)
    }

    // MARK: Words

    private func review(partial: Bool) throws -> HeartReview {
        let records = partial ? Self.records.filter { $0.rate.at < 1_001_200 } : Self.records
        guard case .review(let review) = HeartReview.find(in: records, of: Self.hike) else {
            throw CancellationError()
        }
        return review
    }

    @Test func numbersAreReadWithTheirUnit() throws {
        let words = HeartWords(try review(partial: false))
        #expect(words.average == "120" && words.averageSpoken == "Average 120 beats a minute")
        #expect(words.highestSpoken == "Highest 120 beats a minute" && words.part == nil)
        #expect(words.chart.hasPrefix("Heart rate over the hike. Between 120 and 120 beats a minute, highest after "))
        #expect(
            try HeartWords(review(partial: true)).part?.hasPrefix("From about 20\u{00A0}min of 50\u{00A0}min")
                == true)
    }

    /// Nobody may read it as a verdict, or that the hiker has refused something.
    @Test func saysNothingAboutHealthAndClaimsNoRefusal() throws {
        let all =
            HeartWords.instead(of: .finding(.nothing)) + HeartWords.instead(of: .finding(.tooFew))
            + HeartWords.instead(of: .unreadable)
            + [try review(partial: true)].flatMap {
                [HeartWords($0).chart, HeartWords($0).part ?? ""]
            }
        for text in all {
            for word in [
                "zone", "calor", "too high", "too low", "healthy", "normal", "danger", "refused", "you didn’t",
            ] {
                #expect(!text.lowercased().contains(word), "\(text)")
            }
        }
        #expect(HeartWords.instead(of: .finding(.nothing)).joined().contains("Or TrailGood isn’t allowed to read it"))
    }
}
