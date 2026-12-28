import Foundation
import WaterKit

/// What there is to say about a finished hike beyond its distance and its time. All of it comes from the recording.
public struct HikeReview: Sendable, Hashable {
    /// A mile or a kilometre of the hike, or what was left at its end.
    public struct Part: Sendable, Hashable {
        /// Along the hike, m.
        public let from, to: Double
        /// On the move, s: without breaks and without standing still.
        public let time: Double
        /// It has the full length. Only the last can be shorter.
        public let isWhole: Bool

        /// s for each metre.
        public var pace: Double { time / (to - from) }
    }

    /// How much the hike went up and down.
    public struct Climbed: Sendable, Hashable, Codable {
        public enum Source: String, Sendable, Codable {
            /// The heights of the trails it was on, estimated from a height model.
            case trails
            /// The phone's or the watch's own, only where those were good all along.
            case gps
        }
        /// m
        public var up, down: Double
        public var source: Source
    }

    /// In order. Empty when nothing usable was recorded.
    public let parts: [Part]
    /// Over the whole hike, on the move, s for each metre. Nil for one that hardly went anywhere.
    public let pace: Double?
    /// Nil when it isn't known: never say 0 then.
    public let climb: Climbed?

    /// Less than this share of a mile or a kilometre at the end says nothing about a pace, so it isn't a part.
    static let leastPart = 0.1
}

extension HikeStore {
    private static let climbFile = "climb.json"

    /// Looks through the whole recording, so not for the main thread.
    ///
    /// - Parameters:
    ///   - heights: Those of the trails that the hike was on. Nil when they aren't known.
    ///   - unit: How long each part is, m: a mile or a kilometre.
    public func review(
        of recording: HikeRecording, over heights: TrailHeights?, every unit: Double
    ) throws -> HikeReview {
        let steps = try reviewSteps(of: recording)
        let climb = steps.climb(over: heights)
        note(climb, of: recording, knewTrails: heights != nil)
        return HikeReview(parts: steps.parts(every: unit), pace: steps.pace, climb: climb)
    }

    private func reviewSteps(of recording: HikeRecording) throws -> ReviewSteps {
        var steps = ReviewSteps()
        let tracker = replay(try fixes(of: recording), of: recording) { steps.note($0, $1) }
        // A drive home is no part of it.
        steps.end(at: tracker.end(at: recording.endedAt ?? .infinity).distance)
        return steps
    }

    // MARK: Only the climb

    /// Kept next to the hike, as finding it takes a look through all of the recording, and a year has many hikes.
    private struct Kept: Codable {
        /// Of the way it is found. With another it is found again.
        static let version = 1
        var version = Kept.version
        /// Nil when it was looked for and isn't known.
        var climb: HikeReview.Climbed?
        /// The trails had heights at that time. When not, they can have some with newer data.
        var knewTrails: Bool
    }

    /// How much a finished hike climbed, for the sums of a year: the same as in its review. The first time it looks through the
    /// whole recording, so not for the main thread. Throws when that can't be read now, which isn't the same as not known.
    public func climb(of recording: HikeRecording, over heights: TrailHeights?) throws -> HikeReview.Climbed? {
        if let data = try? Data(contentsOf: folder(of: recording).appending(path: Self.climbFile)),
            let kept = try? JSONDecoder().decode(Kept.self, from: data), kept.version == Kept.version,
            kept.climb?.source == .trails || kept.knewTrails || heights == nil
        {
            return kept.climb
        }
        let climb = try reviewSteps(of: recording).climb(over: heights)
        note(climb, of: recording, knewTrails: heights != nil)
        return climb
    }

    /// If it can't be written now, it is only found again the next time.
    private func note(_ climb: HikeReview.Climbed?, of recording: HikeRecording, knewTrails: Bool) {
        guard recording.endedAt != nil, let data = try? JSONEncoder().encode(Kept(climb: climb, knewTrails: knewTrails))
        else { return }
        // Fails without the folder, so it doesn't bring back a hike that was just deleted.
        try? disk.write(data, to: folder(of: recording).appending(path: Self.climbFile))
    }
}

/// The hike as it went on, to look back at it.
private struct ReviewSteps {
    private struct Step {
        /// So far, m and s.
        var distance: Double
        var moving: Double
        var place: Coordinate?
        /// Above the sea by GPS, m: the sum, and of how many fixes.
        var height = 0.0
        var heights = 0
    }

    /// How far apart the heights are looked up, m.
    private static let step = 20.0
    /// A place further than this from every trail isn't on one, m: how far off GPS and the map can be together.
    private static let besideTrail = 30.0
    /// GPS heights up to this far before and after a place are taken together, m.
    private static let around = 40.0
    /// Less exact ones are left out, and when half of them are less exact than `goodEnough` all are, m.
    private static let heightAccuracy = 15.0
    private static let goodEnough = 10.0
    /// Ups and downs by GPS under this are its own wander, m.
    private static let leastRise = 5.0
    /// A longer part without a height is not guessed, m.
    private static let longestGap = 150.0
    /// So much of the hike has to have heights.
    private static let known = 0.9

    private var steps = [Step(distance: 0, moving: 0)]
    private var accuracies: [Double] = []

    mutating func note(_ time: Double, _ tracker: HikeTracker) {
        guard let fix = tracker.lastFix else { return }
        // What a drive takes back.
        while steps.count > 1, let step = steps.last, step.distance > tracker.distance { steps.removeLast() }
        if let step = steps.last, tracker.distance > step.distance {
            steps.append(Step(distance: tracker.distance, moving: tracker.movingTime, place: fix.coordinate))
        } else if steps.count == 1, steps[0].place == nil || tracker.distance == 0 {
            steps[0].place = fix.coordinate
        }
        guard fix.t == time, let height = fix.altitude, let accuracy = fix.verticalAccuracy,
            accuracy > 0, accuracy <= Self.heightAccuracy
        else { return }
        accuracies.append(accuracy)
        steps[steps.count - 1].height += height
        steps[steps.count - 1].heights += 1
    }

    mutating func end(at distance: Double) { steps.removeAll { $0.distance > distance } }

    private var length: Double { steps.last?.distance ?? 0 }

    var pace: Double? { length >= RecentPace.least ? steps.last.map { $0.moving / length } : nil }

    // MARK: Mile by mile

    func parts(every unit: Double) -> [HikeReview.Part] {
        guard unit > 0, length >= RecentPace.least else { return [] }
        var parts: [HikeReview.Part] = []
        var next = 1
        /// On the move until there, between the two steps around it.
        func moving(at distance: Double) -> Double {
            while next < steps.count - 1, steps[next].distance < distance { next += 1 }
            let (a, b) = (steps[next - 1], steps[next])
            let share = min(max((distance - a.distance) / (b.distance - a.distance), 0), 1)
            return a.moving + share * (b.moving - a.moving)
        }
        var (from, before) = (0.0, 0.0)
        while from < length {
            let isWhole = from + unit <= length
            let to = isWhole ? from + unit : length
            guard isWhole || to - from >= HikeReview.leastPart * unit else { break }
            let time = moving(at: to)
            parts.append(.init(from: from, to: to, time: time - before, isWhole: isWhole))
            (from, before) = (to, time)
        }
        return parts
    }

    // MARK: Up and down

    func climb(over heights: TrailHeights?) -> HikeReview.Climbed? {
        guard length >= 2 * Self.step else { return nil }
        let count = Int((length / Self.step).rounded(.up))
        let distances = (0...count).map { length * Double($0) / Double(count) }
        func climbed(_ heights: [Float?], rise: Double, _ source: HikeReview.Climbed.Source) -> HikeReview.Climbed? {
            guard let all = Self.whole(heights, step: length / Double(count)),
                let profile = ElevationProfile(heights: all, length: length, rise: Float(rise))
            else { return nil }
            return .init(up: profile.climb.rounded(), down: profile.descent.rounded(), source: source)
        }
        if let heights {
            let places = places(at: distances)
            if let climb = climbed(
                heights.heights(near: places, within: Self.besideTrail), rise: ElevationProfile.leastRise, .trails)
            {
                return climb
            }
        }
        let sorted = accuracies.sorted()
        guard !sorted.isEmpty, sorted[sorted.count / 2] <= Self.goodEnough else { return nil }
        return climbed(gps(at: distances), rise: max(Self.leastRise, sorted[sorted.count / 2]), .gps)
    }

    private func places(at distances: [Double]) -> [Coordinate?] {
        var next = 1
        return distances.map { distance in
            while next < steps.count - 1, steps[next].distance < distance { next += 1 }
            let (a, b) = (steps[next - 1], steps[next])
            guard let from = a.place, let to = b.place else { return a.place ?? b.place }
            let share = min(max((distance - a.distance) / (b.distance - a.distance), 0), 1)
            return Coordinate(
                latitude: from.latitude + share * (to.latitude - from.latitude),
                longitude: from.longitude + share * (to.longitude - from.longitude))
        }
    }

    private func gps(at distances: [Double]) -> [Float?] {
        var (first, last) = (0, 0)
        var (sum, count) = (0.0, 0)
        return distances.map { distance in
            while last < steps.count, steps[last].distance <= distance + Self.around {
                (sum, count, last) = (sum + steps[last].height, count + steps[last].heights, last + 1)
            }
            while first < last, steps[first].distance < distance - Self.around {
                (sum, count, first) = (sum - steps[first].height, count - steps[first].heights, first + 1)
            }
            return count > 0 ? Float(sum / Double(count)) : nil
        }
    }

    /// With short parts that have no height filled in between those that have. Nil when too much is missing.
    private static func whole(_ heights: [Float?], step: Double) -> [Float]? {
        let known = heights.indices.filter { heights[$0] != nil }
        guard let first = known.first, let last = known.last, Double(known.count) >= Self.known * Double(heights.count),
            Double(first) * step <= longestGap, Double(heights.count - 1 - last) * step <= longestGap
        else { return nil }
        var all = heights.map { $0 ?? 0 }
        for index in 0..<first { all[index] = all[first] }
        for index in last..<all.count { all[index] = all[last] }
        for (a, b) in zip(known, known.dropFirst()) where b > a + 1 {
            guard Double(b - a) * step <= longestGap else { return nil }
            for index in a + 1..<b { all[index] = all[a] + Float(index - a) / Float(b - a) * (all[b] - all[a]) }
        }
        return all
    }
}

// MARK: A year

/// All hikes of a year together.
public struct HikeYear: Sendable, Hashable, Identifiable {
    public let year: Int
    public let hikes: Int
    /// m
    public let distance: Double
    /// Up, m. Nil unless it is known for each of them: a sum without some would look like all of it.
    public let climb: Double?

    public var id: Int { year }

    /// The newest first. Each hike counts in the year in which it began, by the phone's calendar.
    ///
    /// - Parameters:
    ///   - recordings: Only finished ones count.
    ///   - climbs: How much each went up, m, as far as that is known.
    public static func all(
        _ recordings: [HikeRecording], climbs: [HikeRecording.ID: Double], calendar: Calendar = .current
    ) -> [HikeYear] {
        let finished = recordings.filter { $0.endedAt != nil }
        let years = Dictionary(grouping: finished) {
            calendar.component(.year, from: Date(timeIntervalSince1970: $0.startedAt))
        }
        return years.map { year, hikes in
            let known = hikes.compactMap { climbs[$0.id] }
            return HikeYear(
                year: year, hikes: hikes.count, distance: hikes.reduce(0) { $0 + ($1.distance ?? 0) },
                climb: known.count == hikes.count ? known.reduce(0, +) : nil)
        }.sorted { $0.year > $1.year }
    }
}
