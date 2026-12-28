import Foundation

/// What goes up and down along a part of a walk, m, both counted from zero.
public struct Climb: Sendable, Hashable, Codable {
    public var up: Double
    public var down: Double

    public init(up: Double, down: Double) { (self.up, self.down) = (up, down) }

    /// The same way walked back.
    public var reversed: Climb { Climb(up: down, down: up) }

    static func + (a: Climb, b: Climb) -> Climb { Climb(up: a.up + b.up, down: a.down + b.down) }
}

/// How long a walk, or the rest of one, takes: an estimate, s.
public struct TimeForecast: Sendable, Hashable {
    /// On the move.
    public var walking: Double
    /// In the breaks this hiker usually takes on that length. None while nothing is known of them.
    public var breaks: Double
    /// Of ten such walks about eight end between these two, one sooner and one later.
    public var shortest: Double
    public var longest: Double
    /// Otherwise the time is for level ground, and only `longest` allows for hills.
    public var isClimbKnown: Bool

    /// The middle one, which is what to show.
    public var time: Double { walking + breaks }
}

/// How fast one hiker walks, and how long they rest. Times are seconds, for each metre.
///
/// A walk takes `level` for each metre of its length, `climbing` more for each metre up and `descending` for each metre
/// down. Everyone begins with the rule, and `PaceLearner` moves that by what their own hikes took. It is fixed when a hike
/// starts, and is kept with it: how far, how long and where somebody walked never depends on it.
public struct PersonalPace: Sendable, Hashable {
    /// What it comes from, to say so.
    public struct Basis: Sendable, Hashable, Codable {
        /// How many hikes count. With none it is the rule.
        public var hikes = 0
        /// How far those were, m.
        public var distance = 0.0
        /// The day of the first of them, such as "2026-12-27".
        public var since: String?
        /// The hiker has set the pace on level ground. The rest still comes from the hikes.
        public var isSetByHand = false
        /// How many of the hikes had heights, so that they say something about hills.
        public var hikesWithHeights = 0

        public init() {}
    }

    /// On level ground, s for each metre.
    public internal(set) var level = Self.levelRule
    /// More for each metre up, and for each metre down, s.
    public internal(set) var climbing = Self.climbingRule
    public internal(set) var descending = 0.0
    /// How long the breaks of a very long walk are against the time on the move. Those of a short one are less: see
    /// `breaks(in:)`.
    public internal(set) var resting = 0.0
    /// How far a hike is usually out, against its time: from day to day, and as this is only an estimate.
    var spread = 0.3
    /// The same of `resting`, not against it.
    var restingSpread = 0.2
    /// How far `climbing` can be out, s.
    var climbingSpread = 2.5
    /// How much longer than on level ground this hiker's walks take for their hills.
    var hills = 0.08
    public internal(set) var basis = Basis()

    /// Two miles an hour, and half an hour more for every 1,000 ft up.
    static let levelRule = RouteCourse.levelPace
    static let climbingRule = 1800 / 304.8
    /// GPS wanders, so a hike is measured a little longer than its trail is on the map: by this much with made-up ones. A
    /// pace is for the map.
    static let wander = 1.02
    /// What everyone begins with.
    public static let rule = PersonalPace()

    /// What can be set by hand, s for each metre: 1 to 4.5 miles an hour.
    public static let settable = 3600 / (4.5 * 1609.344)...3600 / 1609.344

    init() {}

    /// The same hiker, but on level ground as fast as they say.
    public func set(byHand level: Double) -> PersonalPace {
        guard level.isFinite else { return self }
        var pace = self
        pace.level = min(max(level, Self.settable.lowerBound), Self.settable.upperBound)
        // Somebody who says so knows it, but not to the last bit, and no day is like the other.
        pace.spread = 0.18
        pace.basis.isSetByHand = true
        return pace
    }

    // MARK: How long

    /// How long this takes on the move, s.
    func walking(_ distance: Double, _ climb: Climb?) -> Double {
        distance * level + (climb.map { $0.up * climbing + $0.down * descending } ?? 0)
    }

    /// The breaks of a walk that takes this long on the move, s. Nobody rests much on a short one: after an hour it is half
    /// of `resting`, and it comes closer to all of it the longer the walk.
    func breaks(in walking: Double) -> Double { resting * Self.restful(walking) }

    static func restful(_ walking: Double) -> Double { walking > 0 ? walking * walking / (walking + 3600) : 0 }

    /// How long a walk takes before it begins. Nil when it is more than a day's walk.
    /// - Parameters:
    ///   - distance: All of it, m.
    ///   - climb: Nil when it isn't known. Then the time is for level ground.
    public func forecast(for distance: Double, climb: Climb?) -> TimeForecast? {
        distance <= RouteCourse.longestWalk
            ? forecast(walking: walking(distance, climb), climb: climb, isClimbKnown: climb != nil) : nil
    }

    /// The same of what the data has. A way that ends where it begins goes down as much as up.
    public func forecast(for walk: Hike.Walk) -> TimeForecast? {
        forecast(for: walk.miles * 1609.344, climb: walk.climbFeet.map { Climb(up: $0 * 0.3048, down: $0 * 0.3048) })
    }

    /// - Parameters:
    ///   - walking: What is still ahead, on the move, s, as today goes.
    ///   - done: How long the hiker has been on the move today, s. The longer, the more is known about today.
    func forecast(walking: Double, climb: Climb?, isClimbKnown: Bool, after done: Double = 0) -> TimeForecast {
        let breaks = resting * (Self.restful(done + walking) - Self.restful(done))
        let unknown = WalkingPace.prior / (WalkingPace.prior + done)
        // Today is as fast as other days or not, some of the way is harder than the rest, and hills cost more or less.
        let day = spread * spread * unknown
        let way = Self.sway * Self.sway * 600 / max(walking, 600)
        let onHills = walking > 0 ? (climb?.up ?? 0) * climbingSpread / walking : 0
        let moving = walking * (day + way + onHills * onHills * unknown).squareRoot()
        let resting = restingSpread * (Self.restful(done + walking) - Self.restful(done))
        let less = Self.eightOfTen * (moving * moving + resting * resting).squareRoot()
        // Most breaks are short, and a few are long.
        let more = Self.eightOfTen * (moving * moving + pow(Self.longRests * resting, 2)).squareRoot()
        // Hills nobody knows of only make it longer.
        let hidden = isClimbKnown ? 0 : walking * hills * unknown.squareRoot()
        return TimeForecast(
            walking: walking, breaks: breaks,
            // Without a break it is still a walk.
            shortest: max(walking + breaks - less, walking * exp(-Self.eightOfTen * (day + way).squareRoot())),
            longest: walking + breaks + more + hidden, isClimbKnown: isClimbKnown)
    }

    /// How far ten minutes of a walk are out against the rest of it.
    private static let sway = 0.13
    private static let longRests = 1.3
    /// So many times the usual error to either side is where eight of ten are.
    private static let eightOfTen = 1.28
}

/// It is saved with the hike under way, so nothing in it may keep that from being read: what is missing or makes no sense
/// is as in the rule.
extension PersonalPace: Codable {
    private enum CodingKeys: String, CodingKey {
        case level, climbing, descending, resting, spread, restingSpread, climbingSpread, hills, basis
    }

    public init(from decoder: Decoder) throws {
        guard let values = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        func read(_ key: CodingKeys, _ sane: ClosedRange<Double>, _ value: inout Double) {
            if let saved = try? values.decode(Double.self, forKey: key), sane.contains(saved) { value = saved }
        }
        read(.level, 0.2...5, &level)
        read(.climbing, 0...30, &climbing)
        read(.descending, -5...30, &descending)
        read(.resting, 0...2, &resting)
        read(.spread, 0...1, &spread)
        read(.restingSpread, 0...2, &restingSpread)
        read(.climbingSpread, 0...10, &climbingSpread)
        read(.hills, 0...2, &hills)
        if let saved = try? values.decode(Basis.self, forKey: .basis) { basis = saved }
    }
}
