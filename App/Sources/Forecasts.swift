import Foundation
import Observation
import TrailKit
import WaterKit

/// The weather on this iPhone, for the screens.
///
/// It is always there for all of Michigan, and a place is only looked up here. So no server learns where somebody looks.
@MainActor @Observable
final class Forecasts {
    /// Looking for newer weather.
    enum Look: Equatable {
        case idle, looking, isNewest
        /// There is a hike, and nobody asked.
        case waitsForHike
        /// With what to tell the hiker.
        case failed(String)
    }

    /// Nil until there is some. How old it is, each text says.
    private(set) var weather: Weather? {
        didSet { onChange() }
    }
    /// The last ones, for what a hiker could know at the start. During a hike all that come.
    @ObservationIgnored private var last: [Weather] = []
    @ObservationIgnored private var isHiking = false
    /// The page needs a moment to show what has come, and the hiker to read it, s.
    private static let timeToRead = 10.0
    /// Newer weather is in use, for the hike under way.
    @ObservationIgnored var onChange: () -> Void = {}
    private(set) var look = Look.idle
    /// What is here was read, so `weather` being nil means that there is none.
    private(set) var hasOpened = false

    private let library: WeatherLibrary
    /// The pictures shown last, as the hiker goes back and forth between them.
    @ObservationIgnored private var pictures: [(key: PictureKey, picture: RainPicture)] = []
    private static let kept = 4

    init(_ library: WeatherLibrary) { self.library = library }

    // MARK: Newer weather

    /// Opens what is here, however old. Asks nobody.
    func open(isHiking: Bool) async {
        if isHiking { self.isHiking = true }
        let opened = await library.open(isHiking: isHiking)
        if last.isEmpty, let opened { last = [opened] }
        weather = opened
        hasOpened = true
    }

    /// Looks for newer weather, unless what is here is new enough or there is a hike.
    ///
    /// - Parameter asked: The hiker wants it now, also on a hike.
    func look(asked: Bool = false) async {
        guard asked || look != .looking else { return }
        let before = look
        look = .looking
        do {
            switch try await library.update(asked: asked) {
            case .new(let new):
                last = (isHiking ? last : last.suffix(1)) + [new]
                (weather, look) = (new, .isNewest)
            case .upToDate:
                weather = await library.weather
                look = .isNewest
            case .waitsForHike: look = .waitsForHike
            // Someone is just putting new weather there, or there is none yet.
            case .notNow: look = asked ? .failed("There’s no newer weather right now. Try again later.") : .idle
            }
        } catch {
            look =
                switch error {
                case .noConnection:
                    .failed("There’s no connection right now. TrailGood tries again when you open it.")
                case .noSpace: .failed(error.localizedDescription)
                case .newerFormat: .failed("The new weather needs a newer version of TrailGood.")
                // Nobody asked, and it is tried again.
                default: asked ? .failed("The new weather didn’t arrive whole. Try again.") : before
                }
        }
        if look == .looking { look = .idle }
    }

    func hikeBegan() async {
        isHiking = true
        await library.hikeBegan()
    }
    func hikeEnded() async {
        isHiking = false
        await library.hikeEnded()
    }

    // MARK: For a place

    /// What the page of a trail and the list say about the weather. Made again whenever `weather` or the minute changes.
    ///
    /// - Parameters:
    ///   - start: When the hike begins. Nil for now.
    ///   - hike: How long it takes, s. Nil for a place without a hike: then it is for the next hours.
    func report(
        at place: Coordinate, from start: Date? = nil, hike: TimeInterval? = nil, now: Date = .now
    ) async -> WeatherReport {
        await Self.report(weather, at: place, from: start ?? now, hike: hike, now: now)
    }

    /// Unpacks what is around the place, so off the main thread.
    @concurrent
    private static func report(
        _ weather: Weather?, at place: Coordinate, from start: Date, hike: TimeInterval?, now: Date
    ) async -> WeatherReport {
        WeatherReport(weather, at: place, from: start, hike: hike, now: now)
    }

    /// For a hike under way. Nil until what is here was read, and with nothing in it when there is none: the first that comes
    /// then is news.
    ///
    /// - Parameters:
    ///   - start: When the hike began.
    ///   - page: The place that the page of the trail had the weather of. The hiker may be somewhere else by now, where other
    ///     alerts hold.
    func weather(
        at place: Coordinate, during time: DateInterval, since start: Date, from page: Coordinate?
    ) async -> HikeWeather? {
        guard hasOpened || weather != nil else { return nil }
        let seen = last.last { $0.cameAt.addingTimeInterval(Self.timeToRead) <= start }
        return await Self.look(weather, at: place, during: time, seen: seen, on: page) ?? HikeWeather()
    }

    @concurrent
    private static func look(
        _ weather: Weather?, at place: Coordinate, during time: DateInterval, seen: Weather?, on page: Coordinate?
    ) async -> HikeWeather? {
        guard let weather else { return nil }
        return HikeWeather(
            forecast: try? weather.forecast(at: place, from: time.start, to: time.end),
            alerts: weather.alerts?.during(time) ?? [],
            known: page.flatMap { seen?.alerts(at: $0, during: time) } ?? [])
    }

    // MARK: The rain map

    /// The steps in time that the rain map has now: the radar first, then the hours to come. Empty without one.
    func rainSteps(at now: Date = .now) -> [RainStep] {
        weather?.rain?.frames(at: now).map { RainStep(frame: $0, now: now) } ?? []
    }

    /// "Forecast from 10 AM", for the hours of the rain map. Nil without one.
    func rainForecast(at now: Date = .now) -> WeatherReport.From? {
        weather?.rain.map { WeatherReport.From($0.age(at: now), now: now) }
    }

    /// What the map shows for a step. Nil when it can't be read, or when newer weather has just taken its place.
    func picture(of step: RainStep, isDark: Bool) async -> RainPicture? {
        guard let rain = weather?.rain, rain.frames.contains(step.frame) else { return nil }
        let key = PictureKey(made: rain.made, step: step.id, isRadar: step.isRadar, isDark: isDark)
        if let known = pictures.first(where: { $0.key == key }) { return known.picture }
        guard let picture = await RainPicture.make(of: step, in: rain, isDark: isDark) else { return nil }
        pictures = pictures.suffix(Self.kept - 1) + [(key, picture)]
        return picture
    }

    private struct PictureKey: Equatable {
        var made, step: Date
        var isRadar, isDark: Bool
    }
}
