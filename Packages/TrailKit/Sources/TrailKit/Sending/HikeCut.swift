import CryptoKit
import Foundation
import WaterKit

/// What of a finished hike would go to TrailGood, and what stays on the iPhone. All of it is worked out on the iPhone, before
/// anything is sent, and the hiker sees both on the map.
///
/// **What is left out.** Everything within a circle around each place that can say who the hiker is, wherever on the walk that
/// is: a loop comes by its start again. Those places are
/// - where the hike began and ended,
/// - where the hiker got into a car and out of it, as far as that shows: `HikeTracker` notices a fast drive, and `rides` a slow
///   one. The ride itself stays here too. One at the speed of a walk looks like a walk, so never promise more than "drives that
///   the app notices",
/// - where they stayed for ten minutes or weren't seen for as long, by a break or without GPS: they may have been at a car or
///   at home. A shorter rest is most often one on the trail, and a circle for each would leave nothing of a hike. It leaves no
///   mark either, as the line goes on where the rest was,
/// - both ends of a gap that is too long for a walk in that time.
///
/// **Why the circle isn't around the place itself.** Two places where a line is cut and the size of the circle give its middle.
/// So the middle is off by up to `farthest`, and the circle is larger by more than that. Whoever finds the middle knows no more
/// than that the place is somewhere within `farthest` of it, each spot there as likely as the next. The circle is always larger
/// by the same, as else its size would tell how far off it is.
///
/// **What nobody knows exactly.** GPS says where the hiker's phone was, about. The door is where they were before the first fix.
/// So the circle is larger once more, by as much as the two can be apart: `unsure`, and for a rougher fix more. What is chosen
/// is then kept around the door, and not only around the fix.
///
/// **Why it stays the same.** Many circles around one home would narrow it down together, as the home has to be near the middle
/// of each. So a circle that was used in a hike that was sent is used again for every place near its middle. It isn't bound to
/// a grid: at the edge of a cell one home would get two circles, and in a large cell whoever knows one place in it, such as a
/// parking lot, would know how far all others are off.
public struct HikeCut: Sendable, Hashable {
    /// How far around those places everything is left out at least.
    public enum Reach: String, Sendable, CaseIterable {
        case quarterMile, halfMile, mile

        /// m.
        public var distance: Double {
            switch self {
            case .quarterMile: 402.336
            case .halfMile: 804.672
            case .mile: 1609.344
            }
        }
    }

    public struct Circle: Sendable, Hashable {
        public var middle: Coordinate
        /// m.
        public var radius: Double
    }

    /// Why it can't be sent.
    public enum Problem: Sendable { case tooShort, notInMichigan }

    /// What goes.
    public let line: HikeLine
    /// What of the walk stays here, for the map.
    public let staysHere: [[Coordinate]]
    public let circles: [Circle]

    public var problem: Problem? {
        line.length < HikeLine.shortest ? .tooShort : line.isInMichigan ? nil : .notInMichigan
    }

    /// m.
    public var lengthHere: Double { staysHere.reduce(0) { $0 + $1.length } }

    // MARK: How it is cut

    /// The middle of a circle is at most this far from the place, m.
    static let farthest = 250.0
    /// A circle of an earlier hike is used again if its middle is at most this far, m. The rest is for GPS, which finds the same
    /// door a little elsewhere each time.
    static let again = 300.0
    /// Only fixes at least as exact as this are sent, m.
    static let exact = 20.0
    /// The place itself is at most this far from an exact fix, m. GPS says how far off it is in two of three cases, and it is
    /// hardly ever off by more than twice that: 40 m. The other 20 m are what one walks in the 15 s before the first fix that
    /// count as none.
    static let unsure = 2 * exact + 20
    /// The circle is larger than what is chosen by this, m.
    static let margin = again + unsure
    /// Rougher ones up to this still say where a hike began and ended, m.
    static let rough = 100.0
    /// Staying or being out of sight for this long may be a visit at home, s, and staying is within this, m.
    static let longStop = 600.0
    static let stopWidth = 75.0
    /// A place further off than this after a gap, m, and faster than this, m/s, wasn't reached on foot.
    static let longJump = 100.0
    static let fastest = 3.0
    /// As fast as this on average, m/s, for this long, s, is a ride: 8 mph. Few people run that fast on a trail, and a car on a
    /// forest road is most often faster. Whoever does run like that sends less of the hike, which does no harm.
    static let ride = 3.5
    static let rideAfter = 30.0
    /// It goes on, and has begun, while it is faster than this, m/s: nobody hikes at 5 mph.
    static let rideEnds = 2.2
    /// A road is up to so many times as long as the way straight ahead. Whoever moved even less than that didn't move as fast as
    /// GPS says. A hiker at 1.4 m/s with a reading of 4 m/s is at 2.9.
    static let mostWinding = 2.6
    /// The same from one fix to the next, where a bend can hide more. A missed ride tells where someone lives, and a hike with two
    /// wrong readings in a row only loses a part, so rather too much than too little.
    static let mostAtOnce = 3.5
    /// One or two fast readings can be wrong, so it takes this many. Two of them do where no reading was slower than `rideEnds`, and
    /// the places aren't either: around wrong ones in a pause or on a walk something is slow.
    static let enoughReadings = 3
    /// Readings further apart than this, s, say nothing about the time between them.
    static let mostBetween = 300.0
    /// Two pieces that end so close to each other are one, m: the hiker rested there.
    static let joined = 30.0
    /// Shorter pieces are left out, m. They would be crumbs between two circles, or along the edge of one.
    static let shortestPiece = 100.0
    /// The line may be off by this, m.
    static let tolerance = 2.0
    /// Places are first taken this far apart, m.
    static let step = 5.0

    /// - Parameters:
    ///   - walk: Where the hiker walked, in pieces.
    ///   - rides: What of the way was no walk. It stays here.
    ///   - places: What may not be told, those that matter most first.
    ///   - used: The middles of the circles of hikes that were sent before, the oldest first.
    ///   - secret: Known only to this iPhone.
    init(
        _ walk: [[Coordinate]], rides: [[Coordinate]] = [], hiding places: [Place], by reach: Reach, used: [Coordinate],
        secret: Data
    ) {
        var circles: [Circle] = []
        for place in places {
            // The middle is at most `near` from the fix, and the place at most `unsure` and `rougher`.
            let near = Self.again + place.rougher
            let radius = reach.distance + near + Self.unsure + place.rougher + place.extra
            if let index = circles.firstIndex(where: { $0.middle.distance(to: place.at) <= near }) {
                circles[index].radius = max(circles[index].radius, radius)
            } else {
                let middle = used.first { $0.distance(to: place.at) <= near } ?? place.at.moved(with: secret)
                circles.append(Circle(middle: middle, radius: radius))
            }
        }
        var (goes, staysHere) = ([[Coordinate]](), rides)
        for line in Self.join(walk) {
            let parts = Self.split(line, by: circles)
            goes += parts.outside.filter { $0.length >= Self.shortestPiece }
            staysHere += parts.inside + parts.outside.filter { $0.length < Self.shortestPiece }
        }
        // No hike is that long. If one is, it gets coarser and not cut off.
        var tolerance = Self.tolerance
        var line = HikeLine(goes.map { Self.thinned($0, tolerance) })
        while line.pieces.reduce(0, { $0 + $1.count }) > HikeLine.mostPoints, tolerance < 50 {
            tolerance *= 2
            line = HikeLine(goes.map { Self.thinned($0, tolerance) })
        }
        if line.pieces.count > HikeLine.mostPieces {
            line = HikeLine(Array(line.pieces.sorted { $0.length > $1.length }.prefix(HikeLine.mostPieces)))
        }
        (self.line, self.staysHere, self.circles) = (line, staysHere, circles)
    }

    /// A place that may not be told.
    struct Place: Equatable {
        var at: Coordinate
        /// How far off GPS says it may be, m.
        var accuracy = 0.0
        /// The hiker can have come this far before GPS found them, or gone after it was lost, m.
        var extra = 0.0

        /// How much further off than an exact one it may be, m. In steps, as the size of the circle shows it.
        var rougher: Double { (max(accuracy - HikeCut.exact, 0) * 2 / 25).rounded(.up) * 25 }
    }

    private static func join(_ walk: [[Coordinate]]) -> [[Coordinate]] {
        walk.filter { !$0.isEmpty }.reduce(into: []) { lines, piece in
            if let last = lines.last?.last, last.distance(to: piece[0]) <= joined {
                lines[lines.count - 1] += piece
            } else {
                lines.append(piece)
            }
        }
    }

    /// Also between two places outside of a circle the way can go through it.
    private static func split(
        _ line: [Coordinate], by circles: [Circle]
    ) -> (outside: [[Coordinate]], inside: [[Coordinate]]) {
        var (outside, inside) = ([[Coordinate]](), [[Coordinate]]())
        var wasInside: Bool?
        for (a, b) in zip(line, line.dropFirst()) {
            let isInside = circles.contains { $0.middle.distance(to: [a, b]) < $0.radius }
            if isInside {
                if wasInside == true { inside[inside.count - 1].append(b) } else { inside.append([a, b]) }
            } else {
                if wasInside == false { outside[outside.count - 1].append(b) } else { outside.append([a, b]) }
            }
            wasInside = isInside
        }
        return (outside, inside)
    }

    /// Only the places that the shape of the line needs. GPS gives one each second, so those of a fast hiker are further apart.
    /// That is why the line is first divided into steps that are the same for everyone, from the end that comes first in what
    /// is sent: then nothing about the places depends on how fast or which way somebody walked.
    static func thinned(_ line: [Coordinate], _ tolerance: Double) -> [Coordinate] {
        let line = HikeLine([line]).pieces.first?.first == HikeLine.rounded(line[0]) ? line : line.reversed()
        var steps = [line[0]]
        var left = step
        for (a, b) in zip(line, line.dropFirst()) {
            let length = a.distance(to: b)
            var along = left
            while along < length {
                steps.append(a.toward(b, along / length))
                along += step
            }
            left = along - length
        }
        steps.append(line[line.count - 1])

        var isKept = [Bool](repeating: false, count: steps.count)
        (isKept[0], isKept[steps.count - 1]) = (true, true)
        var parts = [(0, steps.count - 1)]
        while let (from, to) = parts.popLast() {
            guard to - from > 1 else { continue }
            let chord = [steps[from], steps[to]]
            var (worst, at) = (0.0, from)
            for index in from + 1..<to {
                let distance = steps[index].distance(to: chord)
                if distance > worst { (worst, at) = (distance, index) }
            }
            guard worst > tolerance else { continue }
            isKept[at] = true
            parts += [(from, at), (at, to)]
        }
        return zip(steps, isKept).filter(\.1).map(\.0)
    }
}

extension Coordinate {
    /// A place up to `HikeCut.farthest` away, the same each time. Without the secret nobody can tell where, not even from
    /// another place and its circle.
    fileprivate func moved(with secret: Data) -> Coordinate {
        let place = Data("\(HikeLine.text(latitude)),\(HikeLine.text(longitude))".utf8)
        let code = HMAC<SHA256>.authenticationCode(for: place, using: SymmetricKey(data: secret))
        /// From 0 to 1.
        func share(_ bytes: some Sequence<UInt8>) -> Double {
            Double(bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) / Double(UInt64.max)
        }
        let bytes = Array(code)
        // The root makes every spot within the circle as likely as the next.
        let end = Geo.destination(
            lat: latitude, lon: longitude, bearing: 360 * share(bytes[0..<8]),
            distance: HikeCut.farthest * share(bytes[8..<16]).squareRoot())
        return Coordinate(latitude: end.lat, longitude: end.lon)
    }

    fileprivate func toward(_ other: Coordinate, _ share: Double) -> Coordinate {
        Coordinate(
            latitude: latitude + (other.latitude - latitude) * share,
            longitude: longitude + (other.longitude - longitude) * share)
    }
}

extension HikeStore {
    /// What of a finished hike would go to TrailGood. Only from the GPS of the app, here or on the watch, and never from Apple
    /// Health. A drive isn't part of it, as in `lines`. It doesn't need the trail, so a hike without one can be sent too.
    ///
    /// - Parameters:
    ///   - used: See `SentHikes.circles`.
    ///   - secret: See `SentHikes.secret`.
    public func cut(
        of recording: HikeRecording, leavingOut reach: HikeCut.Reach, used: [Coordinate], secret: Data
    ) throws -> HikeCut {
        let times = recording.startedAt...max(recording.startedAt, recording.endedAt ?? .infinity)
        // One without an accuracy is never exact, so it isn't sent. Every version of the app has saved it.
        let all = try fixes(of: recording).filter {
            times.contains($0.t) && $0.horizontalAccuracy ?? .infinity <= HikeCut.rough
        }
        let exact = all.filter { $0.horizontalAccuracy ?? .infinity <= HikeCut.exact }
        var cars: [Coordinate?] = []
        var (wasDriving, pieces) = (false, 0)
        let path = replay(exact, of: recording) { _, tracker in
            if tracker.isDriving != wasDriving {
                wasDriving = tracker.isDriving
                // Where the hiker got in, and out again: from there on the way is part of the hike.
                cars.append(
                    wasDriving
                        ? tracker.path.last?.last
                        : tracker.path.dropFirst(pieces).first?.first ?? tracker.lastFix?.coordinate)
            }
            pieces = tracker.path.count
        }.path
        let rides = HikeCut.rides(in: all)
        let (walk, ridden) = HikeCut.divide(path, by: rides.map { all[$0.lowerBound].t...all[$0.upperBound].t }, exact)

        var places = [
            path.first?.first, exact.first?.coordinate, path.last?.last, exact.last?.coordinate,
        ].compactMap(\.self).map { HikeCut.Place(at: $0) }
        places += (cars.compactMap(\.self) + HikeCut.stops(in: exact)).map { HikeCut.Place(at: $0) }
        places += rides.flatMap { [all[$0.lowerBound], all[$0.upperBound]] }.map {
            HikeCut.Place(at: $0.coordinate, accuracy: $0.horizontalAccuracy ?? 0)
        }
        // Most often GPS is there at once. If not, the hike began further back than its line does, by up to what one walks in that
        // time, in steps of 100 m.
        func walked(_ time: Double) -> Double { (min(max(time - 15, 0) * 1.5, 900) / 100).rounded(.up) * 100 }
        if let first = all.first {
            places.append(
                HikeCut.Place(
                    at: first.coordinate, accuracy: first.horizontalAccuracy ?? 0,
                    extra: walked(first.t - recording.startedAt)))
        }
        if let last = all.last {
            // The same at the end, such as in a building. A phone that lies still sends no fixes either, and is still there.
            let wentOn = last.speed ?? .infinity >= HikeTracker.Config().minimumSpeed
            places.append(
                HikeCut.Place(
                    at: last.coordinate, accuracy: last.horizontalAccuracy ?? 0,
                    extra: wentOn ? walked((recording.endedAt ?? last.t) - last.t) : 0))
        }
        return HikeCut(walk, rides: ridden, hiding: places, by: reach, used: used, secret: secret)
    }
}

extension HikeCut {
    /// Where the hiker may have been at a car or at home in the middle of the hike.
    static func stops(in fixes: [GPSFix]) -> [Coordinate] {
        var stops: [Coordinate] = []
        for (a, b) in zip(fixes, fixes.dropFirst()) {
            let (time, distance) = (b.t - a.t, a.coordinate.distance(to: b.coordinate))
            if time >= longStop || distance > longJump && distance > fastest * time {
                stops += [a.coordinate, b.coordinate]
            }
        }
        var from = 0
        while from < fixes.count {
            let place = fixes[from].coordinate
            let end = fixes[from...].firstIndex { !$0.coordinate.isNear(place, within: stopWidth) } ?? fixes.count
            if fixes[end - 1].t - fixes[from].t >= longStop {
                stops.append(middle(of: fixes[from..<end]))
                from = end
            } else {
                // Every half minute is often enough to find where one has stayed.
                let next = fixes[from].t + 30
                from = fixes[from...].firstIndex { $0.t >= next } ?? fixes.count
            }
        }
        return stops
    }
    /// Where the hiker was for most of the time. The first and the last of these fixes are still on the way there and on again.
    private static func middle(of fixes: ArraySlice<GPSFix>) -> Coordinate {
        let times = zip(fixes, fixes.dropFirst()).map { $1.t - $0.t }
        func middle(_ value: KeyPath<GPSFix, Double>) -> Double {
            var left = times.reduce(0, +) / 2
            for (fix, time) in zip(fixes, times).sorted(by: { $0.0[keyPath: value] < $1.0[keyPath: value] }) {
                left -= time
                if left <= 0 { return fix[keyPath: value] }
            }
            return fixes[fixes.startIndex][keyPath: value]
        }
        return Coordinate(latitude: middle(\.latitude), longitude: middle(\.longitude))
    }

    /// The parts, from the last fix on foot to the next one, that were faster than people hike or run. `HikeTracker` only calls it
    /// a drive from 7 m/s on, and has to stay as it is: saved hikes are replayed through it.
    ///
    /// The speed that GPS measures shows a ride around bends, but one reading can be wrong. How far apart the places are can't be
    /// wrong like that, but is less than the way between them. So a reading only counts where the hiker moved far enough for it.
    static func rides(in fixes: [GPSFix]) -> [ClosedRange<Int>] {
        // One fix every ten seconds or so: closer together, places say little about the speed.
        var marks = fixes.isEmpty ? [] : [0]
        for index in fixes.indices where fixes[index].t - fixes[marks[marks.count - 1]].t >= 10 { marks.append(index) }
        let speeds = known(fixes)
        // Metres up to each of them: by the readings, by the places alone, and as the places are, one after the other.
        var (read, seen, straight) = ([0.0], [0.0], [0.0])
        for (a, b) in zip(marks, marks.dropFirst()) {
            let time = fixes[b].t - fixes[a].t
            let (from, to) = (fixes[a].horizontalAccuracy ?? 0, fixes[b].horizontalAccuracy ?? 0)
            let apart = fixes[a].coordinate.distance(to: fixes[b].coordinate)
            // Without what the places are out by on average.
            let moved = max(apart * apart - from * from - to * to, 0).squareRoot()
            // The middle one, or the slower of two, so that a wrong one here and there says nothing.
            let sorted = speeds[a...b].sorted()
            let reading = sorted[(sorted.count - 1) / 2] * time
            read.append(read[read.count - 1] + (apart * mostAtOnce >= reading ? max(reading, moved) : moved))
            seen.append(seen[seen.count - 1] + moved)
            straight.append(straight[straight.count - 1] + apart)
        }
        /// Between two of the marks.
        func isFast(_ from: Int, _ to: Int, _ speed: Double) -> Bool {
            let (a, b) = (fixes[marks[from]], fixes[marks[to]])
            let least = speed * (b.t - a.t)
            if to - from >= 2, read[to] - read[from] >= least,
                (straight[to] - straight[from]) * mostWinding >= read[to] - read[from]
            {
                let measured = fixes[marks[from]...marks[to]].compactMap(\.speed)
                let fast = measured.count { $0 >= speed }
                if fast >= enoughReadings { return true }
                if fast >= 2, measured.count >= enoughReadings, measured.allSatisfy({ $0 >= rideEnds }),
                    straight[to] - straight[from] >= rideEnds * (b.t - a.t)
                {
                    return true
                }
            }
            if b.t - a.t >= 4 * rideAfter, seen[to] - seen[from] >= least { return true }
            return a.coordinate.distance(to: b.coordinate) - (a.horizontalAccuracy ?? 0) - (b.horizontalAccuracy ?? 0)
                >= least
        }

        var rides: [ClosedRange<Int>] = []
        // A rough place or a bend hides a ride in half a minute, but not in two.
        for length in [rideAfter, 4 * rideAfter] {
            var to = 0
            for from in marks.indices {
                while to < marks.count, fixes[marks[to]].t - fixes[marks[from]].t < length { to += 1 }
                guard to < marks.count else { break }
                if isFast(from, to, ride) { rides.append(from...to) }
            }
        }
        // Those in a row that agree aren't wrong, however close together the bends put the places.
        var rows: [[Int]] = [[]]
        for index in fixes.indices {
            guard let speed = fixes[index].speed else { continue }
            if speed < ride || rows[rows.count - 1].last.map({ fixes[index].t - fixes[$0].t > mostBetween }) ?? false {
                rows.append([])
            }
            if speed >= ride { rows[rows.count - 1].append(index) }
        }
        for row in rows where row.count >= enoughReadings {
            let (first, last) = (row[0], row[row.count - 1])
            guard fixes[last].t - fixes[first].t >= rideAfter else { continue }
            rides.append(marks.lastIndex { $0 <= first }!...(marks.firstIndex { $0 >= last } ?? marks.count - 1))
        }
        // Both ends to where it was slow.
        func isRidden(_ from: Int) -> Bool {
            read[from + 1] - read[from] >= rideEnds * (fixes[marks[from + 1]].t - fixes[marks[from]].t)
        }
        return rides.map { ride in
            var (from, to) = (ride.lowerBound, ride.upperBound)
            while from > 0, isRidden(from - 1) { from -= 1 }
            while to < marks.count - 1, isRidden(to) { to += 1 }
            return marks[from]...marks[to]
        }
        .sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { all, ride in
            if let last = all.last, ride.lowerBound <= last.upperBound {
                all[all.count - 1] = last.lowerBound...max(last.upperBound, ride.upperBound)
            } else {
                all.append(ride)
            }
        }
    }

    /// The speed at each fix. Where none was measured, it is between those before and after it.
    private static func known(_ fixes: [GPSFix]) -> [Double] {
        func last(_ speeds: some Sequence<Double?>) -> [Double?] {
            var last: Double?
            return speeds.map { speed in
                last = speed ?? last
                return last
            }
        }
        let speeds = fixes.map(\.speed)
        return zip(last(speeds), last(speeds.reversed()).reversed()).map { (($0 ?? $1 ?? 0) + ($1 ?? $0 ?? 0)) / 2 }
    }

    /// Takes what was ridden out of a path. Its places are those of `fixes`, in the same order, which says when each was.
    static func divide(
        _ path: [[Coordinate]], by rides: [ClosedRange<Double>], _ fixes: [GPSFix]
    ) -> (walk: [[Coordinate]], ridden: [[Coordinate]]) {
        guard !rides.isEmpty else { return (path, []) }
        let times = Dictionary(grouping: fixes, by: \.coordinate).mapValues { $0.map(\.t) }
        var (walk, ridden) = ([[Coordinate]](), [[Coordinate]]())
        var now = -Double.infinity
        for piece in path {
            var wasRidden: Bool?
            var last: (place: Coordinate, time: Double)?
            for place in piece {
                now = times[place]?.first { $0 >= now } ?? now
                if let last {
                    let isRidden = rides.contains { $0.lowerBound < now && $0.upperBound > last.time }
                    if isRidden {
                        if wasRidden == true {
                            ridden[ridden.count - 1].append(place)
                        } else {
                            ridden.append([last.place, place])
                        }
                    } else {
                        if wasRidden == false {
                            walk[walk.count - 1].append(place)
                        } else {
                            walk.append([last.place, place])
                        }
                    }
                    wasRidden = isRidden
                }
                last = (place, now)
            }
        }
        return (walk, ridden)
    }
}
