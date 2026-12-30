import Foundation
import HealthKit
import Observation
import TrailKit

/// Where heart rates are read from: Apple Health, or a stand-in for tests.
protocol HeartLibrary: Sendable {
    var isAvailable: Bool { get }
    /// Whether Apple's own question still has to come. What was answered to it Apple doesn't tell an app.
    func hasToAsk() async -> Bool
    func ask() async throws
    /// All there are between two times, Unix seconds. Empty as well when TrailGood isn't allowed to read them.
    func records(from start: Double, to end: Double) async throws -> [HeartRecord]
}

/// Asks to read the heart rate and nothing else. Nothing that comes from here is saved or logged.
struct HealthHearts: HeartLibrary {
    private static let type = HKQuantityType(.heartRate)
    private let health = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func hasToAsk() async -> Bool {
        // Not known is as good as not asked: nothing is read then.
        (try? await health.statusForAuthorizationRequest(toShare: [], read: [Self.type])) != .unnecessary
    }

    func ask() async throws { try await health.requestAuthorization(toShare: [], read: [Self.type]) }

    func records(from start: Double, to end: Double) async throws -> [HeartRecord] {
        let time = HKQuery.predicateForSamples(
            withStart: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        // The watch puts many measurements of a workout into one sample. This gives each of them.
        let all = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: Self.type, predicate: time), options: .includeSample
        ).results(for: health)
        let unit = HKUnit.count().unitDivided(by: .minute())
        var records: [HeartRecord] = []
        for try await one in all {
            records.append(
                HeartRecord(
                    HeartRate(
                        beats: one.quantity.doubleValue(for: unit), at: one.dateInterval.start.timeIntervalSince1970),
                    of: one.sample))
        }
        return records
    }
}

extension HeartRecord {
    /// - Parameter sample: Without one nobody knows where it is from. Then it is no worse than one from any app.
    init(_ rate: HeartRate, of sample: HKSample?) {
        let from = sample?.sourceRevision
        // For a watch this is another one for each watch. What is connected to it, such as a strap, is part of it.
        let source = from?.source.bundleIdentifier ?? ""
        self.init(
            rate: rate, source: source, isFromWatch: Self.isWatch(source, on: from?.productType),
            isTyped: sample?.metadata?[HKMetadataKeyWasUserEntered] as? Bool == true)
    }

    /// Whether the watch itself has measured it, as it does during the workout of a hike. Another app on the watch can save heart rates
    /// too, under its own name. No app but Apple's can have a name like the one of the watch.
    static func isWatch(_ source: String, on product: String?) -> Bool {
        product?.hasPrefix("Watch") == true && source.hasPrefix("com.apple.")
    }
}

/// Whether the hiker wants to see the heart rate of their finished hikes, and what Apple Health has of one. It keeps nothing but
/// the wish itself.
@MainActor @Observable
final class HeartRates {
    /// What there is to show of a hike.
    enum Found: Hashable, Sendable {
        case finding(HeartReview.Finding)
        /// Apple Health can't be read now, as on a locked iPhone.
        case unreadable
    }

    /// Apple's question didn't come up, or was left without an answer.
    private(set) var gotNoAnswer = false
    /// Nil until that is known.
    private var mustAsk: Bool?
    private let wish: Setting<Bool>
    private let library: any HeartLibrary

    init(_ library: any HeartLibrary = HeartRates.ofTheApp, wish: Setting<Bool> = Setting("showsHeartRate") { false }) {
        (self.library, self.wish) = (library, wish)
    }

    var isAvailable: Bool { library.isAvailable }

    /// Never before Apple's question was answered, also when the wish came along in a backup.
    var isOn: Bool { isAvailable && wish.value && mustAsk == false }

    /// Whether a page may offer it. Whoever has turned it off isn't asked again.
    var isOffered: Bool { isAvailable && !isOn && mustAsk != nil && (wish.value || !wish.isChosen) }

    /// When the app comes to the front. Asks nobody anything.
    func look() async { if isAvailable { mustAsk = await library.hasToAsk() } }

    /// Apple's question comes only here, the first time it is turned on.
    func turn(on: Bool) async {
        gotNoAnswer = false
        guard on else { return wish.value = false }
        guard isAvailable else { return }
        if await library.hasToAsk() { try? await library.ask() }
        await look()
        if mustAsk == false { wish.value = true } else { gotNoAnswer = true }
    }

    /// Reads it anew each time.
    func find(for recording: HikeRecording) async -> Found {
        guard isOn, let end = recording.endedAt else { return .finding(.nothing) }
        return await Self.find(for: recording, until: end, in: library)
    }

    @concurrent
    private static func find(
        for recording: HikeRecording, until end: Double, in library: any HeartLibrary
    ) async -> Found {
        do {
            return .finding(
                HeartReview.find(in: try await library.records(from: recording.startedAt, to: end), of: recording))
        } catch {
            return .unreadable
        }
    }

    nonisolated static var ofTheApp: any HeartLibrary {
        #if DEBUG
            if let kind = UserDefaults.standard.string(forKey: "heartRates") { return MadeUpHearts(kind: kind) }
        #endif
        return HealthHearts()
    }
}

#if DEBUG
    /// Heart rates for UI tests, as the simulator of an iPhone has none: `-heartRates all`, `gap`, `few`, `none` or `locked`.
    private struct MadeUpHearts: HeartLibrary {
        let kind: String
        var isAvailable: Bool { true }
        func hasToAsk() async -> Bool { false }
        func ask() async throws {}

        func records(from start: Double, to end: Double) async throws -> [HeartRecord] {
            let every: Double
            switch kind {
            case "all", "gap": every = 5
            case "few": every = (end - start) / 3
            case "locked": throw HealthObstacle.locked
            default: return []
            }
            return stride(from: start + 1, to: end, by: every).compactMap { at in
                let share = (at - start) / (end - start)
                if kind == "gap", (0.35..<0.6).contains(share) { return nil }
                // Up at first, and then as the way goes.
                let beats = 84 + 40 * min(share * 8, 1) + 16 * sin(share * 19) + 5 * sin(share * 97)
                return HeartRecord(
                    rate: HeartRate(beats: beats, at: at), source: "watch", isFromWatch: true, isTyped: false)
            }
        }
    }
#endif
