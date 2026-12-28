import Foundation
import Testing

@testable import TrailKit

struct LookoutTests {
    private let place = MadeUpWeather.place
    private let all = Set(Caution.Kind.allCases)

    private func takes(_ minutes: Double) -> TimeForecast {
        TimeForecast(
            walking: minutes * 60, breaks: 0, shortest: minutes * 50, longest: minutes * 70, isClimbKnown: true)
    }

    private func isDark(_ caution: Caution?) -> Bool { caution?.kind == .dark }

    // MARK: Dark

    @Test func darkIsToldInTimeToTurnAround() throws {
        let light = try #require(Daylight(on: MadeUpWeather.hour(4), at: place)).lastLight
        var lookout = Lookout()
        func now(_ before: Double, end: TimeForecast? = nil, back: TimeForecast? = nil, out: Double = 0) -> Lookout.Now
        {
            .init(time: light.addingTimeInterval(-before * 60), place: place, out: out * 60, end: end, back: back)
        }
        // Back takes up to 70 minutes, and turning around a quarter of an hour.
        #expect(lookout.look(now(90, back: takes(60)), for: all) == nil)
        #expect(lookout.look(now(84, back: takes(60)), for: all) == .dark(at: light, back: 3600))
        // Once is enough.
        #expect(lookout.look(now(80, back: takes(60)), for: all) == nil)

        // Whoever is at the end of the walk before that has no need to turn around.
        var walk = Lookout()
        #expect(walk.look(now(84, end: takes(70), back: takes(60)), for: all) == nil)
        #expect(isDark(walk.look(now(84, end: takes(80), back: takes(60)), for: all)))

        // Without a way back it is about as far as it was here.
        var lost = Lookout()
        #expect(lost.look(now(84, out: 60), for: all) == nil)
        #expect(lost.look(now(84, out: 70), for: all) == .dark(at: light, back: nil))

        // Who goes out in the dark knows it, and who doesn't want to hear of it doesn't.
        var night = Lookout()
        #expect(night.look(now(-5, back: takes(60)), for: all) == nil)
        #expect(night.look(now(30, back: takes(60)), for: [.weather, .battery]) == nil)
    }

    @Test func onTheWayBackDarkIsOnlyToldWhenItComesFirst() throws {
        let light = try #require(Daylight(on: MadeUpWeather.hour(4), at: place)).lastLight
        var lookout = Lookout()
        func now(_ before: Double) -> Lookout.Now {
            .init(
                time: light.addingTimeInterval(-before * 60), place: place, out: 0, back: takes(60), isGoingBack: true)
        }
        #expect(lookout.look(now(71), for: all) == nil)
        #expect(isDark(lookout.look(now(69), for: all)))
    }

    // MARK: Weather

    private func forecast(_ change: (inout MadeUpWeather) -> Void) async throws -> Forecast {
        try #require(
            try await MadeUpWeather.weather(change)
                .forecast(at: place, from: MadeUpWeather.hour(1), to: MadeUpWeather.hour(12)))
    }

    @Test func rainIsToldAnHourAheadAndOnce() async throws {
        let forecast = try await forecast {
            $0.chance = { $0 == 5 ? 70 : 0 }
            $0.falls = { $0 == 5 ? "rain" : "none" }
        }
        var lookout = Lookout()
        func now(_ hour: Double, end: TimeForecast? = nil) -> Lookout.Now {
            .init(time: MadeUpWeather.hour(hour), place: place, out: 0, end: end, forecast: forecast)
        }
        #expect(lookout.look(now(3.9), for: all) == nil)
        // Back at the car by then.
        #expect(lookout.look(now(4.1, end: takes(30)), for: all) == nil)
        #expect(lookout.look(now(4.1), for: [.dark, .battery]) == nil)
        guard case .rain(let within, let kinds, let made, _)? = lookout.look(now(4.1), for: all) else {
            Issue.record("No rain")
            return
        }
        #expect(within == MadeUpWeather.time(5, 6) && kinds == [.rain] && made == forecast.made)
        #expect(lookout.look(now(4.5), for: all) == nil && lookout.look(now(5.5), for: all) == nil)
    }

    @Test func thunderGoesBeforeTheRainInIt() async throws {
        let forecast = try await forecast {
            $0.chance = { $0 == 5 ? 70 : 0 }
            $0.falls = { $0 == 5 ? "rain" : "none" }
            $0.thunder = { $0 == 5 ? 40 : 0 }
        }
        var lookout = Lookout()
        let now = Lookout.Now(time: MadeUpWeather.hour(4.5), place: place, out: 0, forecast: forecast)
        #expect(lookout.look(now, for: all) == .thunder(within: MadeUpWeather.time(5, 6), made: forecast.made, back: nil))
        #expect(lookout.look(now, for: all) == nil)
    }

    @Test func anOldForecastSaysNothing() async throws {
        let forecast = try #require(
            try await MadeUpWeather.weather { $0.thunder = { [5, 30].contains($0) ? 40 : 0 } }
                .forecast(at: place, from: MadeUpWeather.hour(1), to: MadeUpWeather.hour(32)))
        var lookout = Lookout()
        func now(_ hour: Double) -> Lookout.Now {
            .init(time: MadeUpWeather.hour(hour), place: place, out: 0, forecast: forecast)
        }
        #expect(lookout.look(now(29.5), for: [.weather]) == nil)
        #expect(lookout.look(now(4.5), for: [.weather]) != nil)
    }

    @Test func aSevereAlertIsToldUnlessItWasThereBefore() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.alerts = [
                MadeUpWeather.alert("before", "Flood Warning", "Severe", from: 1, to: 9, placed: false),
                MadeUpWeather.alert("mild", "Wind Advisory", "Moderate", from: 4, to: 9, placed: false),
                MadeUpWeather.alert("storm", "Tornado Warning", "Extreme", from: 4, to: 9, placed: false),
            ]
        }
        let alerts = try #require(weather.alerts(at: place, during: MadeUpWeather.time(1, 9)))
        var lookout = Lookout()
        func now(_ hour: Double, _ alerts: [WeatherAlert]?) -> Lookout.Now {
            .init(time: MadeUpWeather.hour(hour), place: place, out: 0, alerts: alerts)
        }
        lookout.begin(with: alerts, at: MadeUpWeather.hour(2))
        #expect(lookout.look(now(2, nil), for: all) == nil && lookout.look(now(2, alerts), for: all) == nil)
        guard case .alert(let told)? = lookout.look(now(3.5, alerts), for: all) else {
            Issue.record("No alert")
            return
        }
        #expect(told.id == "storm")
        #expect(lookout.look(now(4, alerts), for: all) == nil)
        // It began while the app was closed.
        lookout = Lookout()
        lookout.begin(with: alerts, at: MadeUpWeather.hour(2))
        #expect(lookout.look(now(6, alerts), for: all) == .alert(told))
    }

    /// It doesn't wait until something else has been told for long enough, nor for an estimate to change.
    @Test func aSevereAlertGoesBeforeEverythingElse() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.thunder = { $0 == 5 ? 40 : 0 }
            $0.alerts = [MadeUpWeather.alert("storm", "Tornado Warning", "Extreme", from: 5, to: 9, placed: false)]
        }
        let forecast = try weather.forecast(at: place, from: MadeUpWeather.hour(1), to: MadeUpWeather.hour(12))
        func now(_ alerts: [WeatherAlert]) -> Lookout.Now {
            .init(
                time: MadeUpWeather.hour(4.5), place: place, out: 0, end: takes(10), forecast: forecast, alerts: alerts,
                battery: 0.1)
        }
        let alerts = try #require(weather.alerts?.all)
        var lookout = Lookout()
        // Back at the car before the thunder, so it is the battery.
        let battery = lookout.look(now([]), for: all)
        #expect(battery?.kind == .battery)
        #expect(lookout.look(now([]), for: all, over: battery) == nil)
        #expect(lookout.look(now(alerts), for: [.dark, .battery], over: battery) == nil)
        let alert = lookout.look(now(alerts), for: all, over: battery)
        #expect(alert == .alert(alerts[0]))
        #expect(lookout.look(now(alerts), for: all, over: alert) == nil && lookout.look(now(alerts), for: all) == nil)
    }

    /// The first weather this phone ever got came during the hike, so nobody has seen its alerts.
    @Test func anAlertThatIsNewOnThePhoneIsToldThoughItHoldsAlready() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.alerts = [MadeUpWeather.alert("storm", "Tornado Warning", "Extreme", from: 1, to: 9, placed: false)]
        }
        let alerts = try #require(weather.alerts(at: place, during: MadeUpWeather.time(2, 9)))
        var lookout = Lookout()
        lookout.begin(with: [], at: MadeUpWeather.hour(1))
        let now = Lookout.Now(time: MadeUpWeather.hour(2), place: place, out: 0, alerts: alerts)
        guard case .alert(let told)? = lookout.look(now, for: all) else {
            Issue.record("No alert")
            return
        }
        #expect(told.id == "storm" && lookout.look(now, for: all) == nil)
    }

    // MARK: Battery

    @Test func theBatteryIsToldWhileItLastsForTheWayBack() {
        var lookout = Lookout()
        func now(_ minutes: Double, _ level: Double?, back: TimeForecast? = nil) -> Lookout.Now {
            .init(
                time: MadeUpWeather.hour(4).addingTimeInterval(minutes * 60), place: place, out: 600, back: back,
                battery: level)
        }
        // It loses 30 % an hour, so 40 % last 80 minutes. Back takes up to 35, with something to spare 59.
        #expect(lookout.look(now(0, 0.7, back: takes(30)), for: all) == nil)
        #expect(lookout.look(now(60, 0.4, back: takes(30)), for: all) == nil)
        #expect(lookout.look(now(60, 0.4, back: takes(60)), for: all) == .battery(0.4, back: 3600))
        #expect(lookout.look(now(70, 0.05, back: takes(60)), for: all) == nil)

        // Low is low, a little sooner when no way back is known. Charging, nothing is.
        var low = Lookout()
        #expect(low.look(now(0, nil), for: all) == nil && low.look(now(1, 0.18, back: takes(5)), for: all) == nil)
        #expect(low.look(now(2, 0.18), for: all) == .battery(0.18, back: nil))
    }

    // MARK: Order

    @Test func oneThingAtATime() async throws {
        let light = try #require(Daylight(on: MadeUpWeather.hour(4), at: place)).lastLight
        var lookout = Lookout()
        let now = Lookout.Now(
            time: light.addingTimeInterval(-600), place: place, out: 0, back: takes(30), battery: 0.1)
        #expect(isDark(lookout.look(now, for: all)))
        #expect(lookout.look(now, for: all) == .battery(0.1, back: 1800))
        #expect(lookout.look(now, for: all) == nil)
    }
}
