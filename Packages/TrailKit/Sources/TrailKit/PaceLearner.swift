import Foundation

/// Learns from finished hikes how fast one hiker is.
///
/// It is a weighted least squares fit of three numbers, the pace on level ground and what a metre up and a metre down add,
/// that begins with the rule as if that were a hike too. So one hike moves it some of the way, and ten nearly all of it. A
/// number that the hikes say nothing about, such as that for hills where all is flat, stays as in the rule.
enum PaceLearner {
    /// How far a hiker is from the rule before anything is known, against `level`, and in s for each metre up and down.
    private static let doubt = (level: 0.25, up: 2.5, down: 1.5)
    /// How far one hike is out from the next, and how many hikes that guess is worth.
    private static let usualSpread = (0.15, 4.0)
    /// The same for breaks, and how many hikes it is worth that nobody is known to rest.
    private static let usualRestingSpread = (0.2, 3.0)
    private static let noRest = 0.25
    /// After this many days a hike counts half as much.
    private static let halfLife = 365.0
    /// A hike of this long, s, counts half as much as one of a whole day.
    private static let halfTime = 1200.0
    /// A hike this many times further out than usual counts half as much, and one twice as far out hardly.
    private static let farOut = 2.5

    static func learn(from efforts: [HikeEffort]) -> PersonalPace { find(from: efforts).pace }

    /// What was learned, and from which hikes: not from those that are far out, and so say little about what is usual.
    static func find(from efforts: [HikeEffort]) -> (pace: PersonalPace, counted: Set<HikeEffort.ID>) {
        // In one order, as sums depend on it in the last digit.
        let hikes = efforts.filter(\.isWorthLearningFrom).sorted {
            ($0.day, $0.id.uuidString) < ($1.day, $1.id.uuidString)
        }
        var pace = PersonalPace.rule
        guard let newest = hikes.last?.day else { return (pace, []) }
        let weights = hikes.map {
            pow(0.5, Double(newest - $0.day) / halfLife) * $0.time / ($0.time + halfTime)
        }

        // The middle one first: a hike with a child, or on skis, must not decide what is usual.
        let middle = median(zip(hikes, weights).map { ($0.time / byRule($0, .rule), $1) } + [(1, 0.3)])
        pace.level *= middle
        var spread = usualSpread.0
        var trust = [Double](repeating: 1, count: hikes.count)
        var known = doubt.level
        for _ in 0..<6 {
            let out = hikes.map { $0.time / byRule($0, pace) - 1 }
            trust = out.map { 1 / (1 + pow($0 / (farOut * spread), 4)) }
            let sum = zip(out, weights).reduce(0) { $0 + $1.1 * min($1.0 * $1.0, pow(3 * usualSpread.0, 2)) }
            let count = weights.reduce(0, +)
            spread = ((usualSpread.1 * usualSpread.0 * usualSpread.0 + sum) / (usualSpread.1 + count)).squareRoot()

            var fit = Fit(
                [PersonalPace.levelRule, PersonalPace.climbingRule, 0],
                give: [doubt.level * PersonalPace.levelRule, doubt.up, doubt.down])
            for (i, hike) in hikes.enumerated() {
                let all = byRule(hike, pace)
                for part in hike.parts {
                    let time = pace.walking(part.distance / PersonalPace.wander, part.climb)
                    guard time > 0 else { continue }
                    // As a share of what it should have taken: an error of a tenth is one, however long the hike.
                    fit.add(
                        [part.distance / PersonalPace.wander / time, part.climb.up / time, part.climb.down / time],
                        is: part.time / time,
                        weight: weights[i] * trust[i] * time / all / (spread * spread))
                }
            }
            let (found, errors) = fit.solve()
            pace.level = min(max(found[0], 0.3), 3.5)
            pace.climbing = min(max(found[1], 0), 20)
            // Down a gentle hill is a little faster than level, but the sum of a walk never gets shorter by hills.
            pace.descending = min(max(found[2], -0.3 * pace.climbing), 15)
            (known, pace.climbingSpread) = (errors[0] / pace.level, errors[1])
        }
        pace.spread = (spread * spread + known * known).squareRoot()
        let counted = hikes.indices.filter { trust[$0] >= 0.3 }
        pace.hills = min(
            mean(
                counted.filter { hikes[$0].hasHeights }.map { i in
                    let level = hikes[i].distance / PersonalPace.wander * pace.level
                    return (max(byRule(hikes[i], pace) / level - 1, 0), weights[i])
                }, and: PersonalPace.rule.hills, worth: 1), 1)

        // Longer hikes say more about breaks.
        let rests = counted.compactMap { i -> (share: Double, weight: Double)? in
            let hike = hikes[i]
            return (min(hike.breaks / PersonalPace.restful(hike.time), 1), weights[i] * hike.time / (hike.time + 3600))
        }
        pace.resting = mean(rests, and: 0, worth: noRest)
        let squares = mean(
            rests.map { (pow($0.share - pace.resting, 2), $0.weight) }, and: pow(usualRestingSpread.0, 2),
            worth: usualRestingSpread.1)
        pace.restingSpread = squares.squareRoot()

        pace.basis.hikes = counted.count
        pace.basis.hikesWithHeights = counted.filter { hikes[$0].hasHeights }.count
        pace.basis.distance = counted.reduce(0) { $0 + hikes[$1].distance }
        pace.basis.since = counted.first.map { HikeEffort.date(ofDay: hikes[$0].day) }
        return (pace, Set(counted.map { hikes[$0].id }))
    }

    private static func byRule(_ hike: HikeEffort, _ pace: PersonalPace) -> Double {
        hike.parts.reduce(0) { $0 + pace.walking($1.distance / PersonalPace.wander, $1.climb) }
    }

    private static func mean(_ values: [(Double, Double)], and prior: Double, worth: Double) -> Double {
        let sum = values.reduce(prior * worth) { $0 + $1.0 * $1.1 }
        return sum / values.reduce(worth) { $0 + $1.1 }
    }

    /// Half of the weight is on either side of it.
    private static func median(_ values: [(Double, Double)]) -> Double {
        let sorted = values.sorted { $0.0 < $1.0 }
        let half = sorted.reduce(0) { $0 + $1.1 } / 2
        var sum = 0.0
        for (value, weight) in sorted {
            sum += weight
            if sum >= half { return value }
        }
        return 1
    }
}

/// Least squares with three unknowns, each held to where it begins as if by a spring.
private struct Fit {
    private let start: [Double]
    private var matrix: [[Double]]
    private var right = [0.0, 0, 0]

    /// - Parameter give: How far each may well be from its start.
    init(_ start: [Double], give: [Double]) {
        self.start = start
        matrix = (0..<3).map { i in (0..<3).map { i == $0 ? 1 / (give[i] * give[i]) : 0 } }
    }

    mutating func add(_ x: [Double], is y: Double, weight: Double) {
        let out = y - zip(x, start).reduce(0) { $0 + $1.0 * $1.1 }
        for i in 0..<3 {
            right[i] += weight * x[i] * out
            for j in 0..<3 { matrix[i][j] += weight * x[i] * x[j] }
        }
    }

    /// The three numbers, and how far each can be out.
    func solve() -> (values: [Double], errors: [Double]) {
        // Turned into its inverse from column to column. The springs keep it from being singular.
        var a = matrix
        var inverse = [[1.0, 0, 0], [0, 1, 0], [0, 0, 1]]
        for i in 0..<3 {
            let pivot = a[i][i]
            for k in 0..<3 { (a[i][k], inverse[i][k]) = (a[i][k] / pivot, inverse[i][k] / pivot) }
            for j in 0..<3 where j != i {
                let share = a[j][i]
                for k in 0..<3 {
                    a[j][k] -= share * a[i][k]
                    inverse[j][k] -= share * inverse[i][k]
                }
            }
        }
        let values = (0..<3).map { i in start[i] + (0..<3).reduce(0) { $0 + inverse[i][$1] * right[$1] } }
        return (values, (0..<3).map { inverse[$0][$0].squareRoot() })
    }
}
