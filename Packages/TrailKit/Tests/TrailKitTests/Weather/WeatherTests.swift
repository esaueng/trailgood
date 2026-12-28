import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Files that the data project has made from those of NOAA, and what its own code reads in them. `Fixtures/make.py` cuts them.
struct PublishedWeatherTests {
    private struct Expected: Decodable {
        struct Place: Decodable {
            var latitude, longitude: Double
            var values: [String: [Double]]
            var fog: [Int]
        }
        struct Picture: Decodable {
            var at: Int
            var counts: [String: Int]
        }
        var run: Int
        var fields: [String: [[Int]]]
        var places: [String: Place]
        var rain: [Picture]
    }
    private static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")
    private static let expected = Result {
        try JSONDecoder().decode(Expected.self, from: Data(contentsOf: folder.appending(path: "expected.json")))
    }

    @Test(arguments: ["pines", "mountains", "shore"])
    func theForecastIsReadAsItWasWritten(_ name: String) throws {
        let expected = try Self.expected.get()
        let place = try #require(expected.places[name])
        let grid = try ForecastGrid(Self.folder.appending(path: "forecast.grid"))
        #expect(grid.run == Date(timeIntervalSince1970: Double(expected.run)))
        let around = try #require(try grid.around(Coordinate(latitude: place.latitude, longitude: place.longitude)))
        #expect(place.values.count == ForecastGrid.Field.allCases.count - 2)
        for (field, values) in place.values {
            let field = try #require(ForecastGrid.Field(rawValue: field))
            let found = try grid.values(of: field, around)
            #expect(found.count == values.count)
            for (a, b) in zip(found, values) { #expect(abs(a - b) < 1e-5, "\(field)") }
        }
        #expect(try grid.names(of: .fog, around) == place.fog.map { $0 == 1 ? "yes" : "no" })
        for field in ForecastGrid.Field.allCases {
            let hours = grid.times(of: field).map {
                [$0.from, $0.to].map { Int($0.timeIntervalSince(grid.run) / 3600) }
            }
            #expect(hours.map { $0[0] } == expected.fields[field.rawValue]?[0])
            #expect(hours.map { $0[1] } == expected.fields[field.rawValue]?[1])
        }
    }

    @Test func nothingIsMadeUpWhereThereIsNoForecast() throws {
        let grid = try ForecastGrid(Self.folder.appending(path: "forecast.grid"))
        // Further out on the lake than the last point with values, a tile that was cut out, and outside of the grid.
        for (latitude, longitude) in [(44.885, -86.15), (42.3, -83.7), (40.0, -84.0), (44.9, -100.0), (.nan, -84.0)] {
            #expect(try grid.around(Coordinate(latitude: latitude, longitude: longitude)) == nil)
        }
        try grid.check()
    }

    @Test func aFileThatIsNoneIsRefused() throws {
        let good = try Data(contentsOf: Self.folder.appending(path: "rain.grid"))
        let url = try temporaryFolder().appending(path: "x.grid")
        for data in [
            Data(), Data("TGWX".utf8), Data("TGWX".utf8) + Data(repeating: 255, count: 40), good.prefix(200),
            Data("ABCD".utf8) + good.dropFirst(4),
        ] {
            try data.write(to: url)
            #expect(throws: LibraryProblem.damaged("x.grid")) { try RainMap(url) }
        }
        // Whole at its head and cut off after it.
        try good.dropLast(100).write(to: url)
        #expect(throws: LibraryProblem.damaged("x.grid")) { try RainMap(url).check() }
    }

    @Test func thePicturesAreReadAsTheyWereWritten() throws {
        let map = try RainMap(Self.folder.appending(path: "rain.grid"))
        let expected = try Self.expected.get().rain
        #expect(map.frames.count == expected.count && map.frames.first?.source == .radar)
        #expect(map.area == .init(west: -92.5, south: 40.9, east: -81.5, north: 49.1))
        for (frame, picture) in zip(map.frames, expected) {
            #expect(frame.time == Date(timeIntervalSince1970: Double(picture.at)))
            let pixels = try map.pixels(of: frame)
            #expect(Dictionary(pixels.map { ("\($0)", 1) }, uniquingKeysWith: +) == picture.counts)
            #expect(pixels.allSatisfy { RainMap.Step(rawValue: $0) != nil })
        }
    }

    /// Those of Christmas 2026, with a storm on its way as a polygon and warnings for whole counties.
    @Test func theAlertsAreReadWhole() throws {
        let data = try Gzip.decompress(Data(contentsOf: Self.folder.appending(path: "alerts.json.gz")), limit: 1 << 20)
        let alerts = try JSONDecoder().decode(AlertList.self, from: data).value
        #expect(alerts.all.count == 3 && alerts.all.allSatisfy(\.isPlaced))
        let storm = try #require(alerts.all.first { $0.event == "Winter Storm Warning" })
        #expect(storm.severity == .severe && storm.source.hasPrefix("NWS") && storm.to != nil)
        // To the last word.
        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let texts = try #require(raw["alerts"] as? [[String: Any]])
        #expect(alerts.all.map(\.text) == texts.map { $0["text"] as? String })
        #expect(alerts.all.map(\.advice) == texts.map { $0["advice"] as? String })
        #expect(alerts.all.map(\.headline) == texts.map { $0["headline"] as? String })
        let time = DateInterval(start: storm.from, duration: 3600)
        // Muskegon and Grand Rapids are in it. Alpena and Marquette aren't.
        for (latitude, longitude, isIn) in [
            (43.234, -86.248, true), (42.963, -85.668, true), (45.062, -83.433, false), (46.547, -87.395, false),
        ] {
            let found = alerts.at(Coordinate(latitude: latitude, longitude: longitude), during: time)
            #expect(found.contains(storm) == isIn, "\(latitude), \(longitude)")
        }
    }
}

struct ForecastTests {
    private let place = MadeUpWeather.place
    private func hour(_ hours: Double) -> Date { MadeUpWeather.hour(hours) }
    private var detroit: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }

    @Test func anHourSaysWhatItIs() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.temperature = { Double($0) }
            $0.chance = { $0 == 3 ? 60 : 5 }
            $0.water = { $0 == 3 ? 2 : 0 }
            $0.falls = { $0 == 3 ? "rain" : "none" }
            $0.isFoggy = { $0 == 4 }
            $0.clouds = { $0 == 5 ? 100 : 0 }
            $0.thunder = { $0 == 6 ? 40 : 0 }
        }
        #expect(weather.forecastMade == MadeUpWeather.run)
        let forecast = try #require(try weather.forecast(at: place, from: hour(2.5), to: hour(9)))
        #expect(forecast.made == MadeUpWeather.run)
        // The one that has begun already, up to the last that begins before the end.
        #expect(forecast.hours.map(\.during) == (2..<9).map { MadeUpWeather.time(Double($0), Double($0) + 1) })
        #expect(forecast.hours.map(\.temperature) == (2..<9).map(Double.init))
        #expect(forecast.hours.map(\.condition) == [.clear, .rain, .fog, .cloudy, .thunder, .clear, .clear])
        let rain = try #require(forecast.hour(at: hour(3.9))).precipitation
        #expect(rain == .init(chance: 0.6, water: 2, snow: 0, kind: .rain, during: MadeUpWeather.time(3, 4)))
        #expect(forecast.hours[0].precipitation.kind == nil && forecast.hours[0].feelsLike == 8)
        #expect(forecast.hour(at: hour(9)) == nil && forecast.hour(at: hour(1)) == nil)
    }

    /// Later on there are only a few values a day, and nobody may take one for an hour.
    @Test func laterTheHoursAreLonger() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.chance = { $0 == 42 ? 70 : 0 }
            $0.water = { $0 == 42 ? 6 : 0 }
            $0.falls = { $0 == 42 ? "snow" : "none" }
        }
        let forecast = try #require(try weather.forecast(at: place, from: hour(40), to: hour(50)))
        #expect(forecast.hours.first?.during == MadeUpWeather.time(39, 42))
        #expect(forecast.hours[1].during == MadeUpWeather.time(42, 45))
        #expect(forecast.hours[1].precipitation.during == MadeUpWeather.time(42, 48))
        #expect(forecast.hours[1].isFoggy == nil)
        // The snow counts once, though two of these hours are in its time, and only the share that is in the hike.
        let hike = try #require(try weather.hike(at: place, start: hour(45), duration: 6 * 3600))
        #expect(hike.water == 3 && hike.wet == [MadeUpWeather.time(45, 48)] && hike.kinds == [.snow])
        #expect(hike.precipitation?.chance == 0.7 && hike.precipitation?.during == MadeUpWeather.time(42, 48))
    }

    @Test func anOldForecastIsNotForNow() async throws {
        let weather = try await MadeUpWeather.weather()
        #expect(try weather.forecast(at: place, from: hour(72), to: hour(80)) == nil)
        #expect(try weather.forecast(at: place, from: hour(71), to: hour(80))?.hours.count == 1)
        #expect(try weather.hike(at: place, start: hour(73), duration: 3600) == nil)
        #expect(try weather.forecast(at: Coordinate(latitude: 42, longitude: -83), from: hour(1), to: hour(9)) == nil)
        let forecast = try #require(try weather.forecast(at: place, from: hour(1), to: hour(9)))
        #expect(forecast.age(at: hour(12)) == .recent(MadeUpWeather.run))
        #expect(forecast.age(at: hour(12.1)) == .old(MadeUpWeather.run))
        // The clock of the phone is wrong.
        #expect(forecast.age(at: hour(-1)).isOld)
    }

    @Test func aHikeIsOnlyItsOwnTime() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.temperature = { 10 + Double($0) }
            $0.feels = { 9 + Double($0) }
            $0.wind = { $0 == 5 ? 9 : 2 }
            $0.gust = { $0 == 5 ? 14 : 1 }
            $0.chance = { (4...6).contains($0) ? 50 : $0 == 8 ? 80 : 20 }
            $0.water = { (4...6).contains($0) ? 1 : 0 }
            $0.falls = { _ in "rain" }
            $0.thunder = { $0 == 6 ? 10 : 0 }
        }
        // From half past 3 to half past 6.
        let hike = try #require(try weather.hike(at: place, start: hour(3.5), duration: 3 * 3600))
        #expect(hike.isWhole && hike.during == MadeUpWeather.time(3.5, 6.5) && hike.made == MadeUpWeather.run)
        #expect(hike.low == 13.5 && hike.high == 16.5 && hike.feelsLow == 12.5 && hike.feelsHigh == 15.5)
        #expect(hike.wind == 9 && hike.gust == 14)
        #expect(hike.wet == [MadeUpWeather.time(4, 6.5)] && hike.water == 2.5)
        #expect(hike.precipitation?.chance == 0.5 && hike.thunder?.value == 0.1)
        #expect(hike.hours.map(\.during.start) == [3, 4, 5, 6].map { hour($0) })
        // Two showers with a break, with a lower limit for what counts.
        let long = try #require(try weather.forecast(at: place, from: hour(1), to: hour(12)))
        #expect(
            long.outlook(for: MadeUpWeather.time(1, 12))?.wet == [MadeUpWeather.time(4, 7), MadeUpWeather.time(8, 9)])
        #expect(long.outlook(for: MadeUpWeather.time(1, 12), likely: 0.9)?.wet == [])
        // The gusts are never below the wind.
        #expect(long.hours[0].gust == 2)
        // A hike that nobody has said the length of.
        let moment = try #require(try weather.hike(at: place, start: hour(5), duration: 0))
        #expect(moment.low == 15 && moment.high == 15 && moment.wind == 9 && moment.water == 0)
        #expect(moment.precipitation?.during == MadeUpWeather.time(5, 6))
    }

    @Test func aHikeBeyondTheForecastSaysSo() async throws {
        let weather = try await MadeUpWeather.weather()
        let hike = try #require(try weather.hike(at: place, start: hour(70), duration: 5 * 3600))
        #expect(!hike.isWhole && hike.during == MadeUpWeather.time(70, 72))
        // One that began before the forecast did.
        let early = try #require(try weather.hike(at: place, start: hour(-1), duration: 5 * 3600))
        #expect(!early.isWhole && early.during == MadeUpWeather.time(1, 4))
    }

    /// Between two values that are 3 hours apart it is neither the one nor the other.
    @Test func theEndsOfAHikeLieBetweenTheValues() async throws {
        let weather = try await MadeUpWeather.weather { $0.temperature = { $0 < 36 ? 0 : Double($0 - 36) } }
        let hike = try #require(try weather.hike(at: place, start: hour(40), duration: 3600))
        #expect(abs(hike.low - 4) < 1e-9 && abs(hike.high - 5) < 1e-9)
    }

    @Test func aDayIsOneOfThePhone() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.temperature = { $0 == 20 ? -4 : 5 }
            $0.high = { [0: 11, 24: 12.5, 48: 13][$0]! }
        }
        let forecast = try #require(try weather.forecast(at: place, from: hour(1), to: hour(72)))
        // Midnight is 16 hours after the run.
        let today = try #require(forecast.day(hour(2), calendar: detroit))
        #expect(today.during == MadeUpWeather.time(1, 16) && !today.isWhole && today.high == 11 && today.low == 5)
        let tomorrow = try #require(forecast.day(hour(20), calendar: detroit))
        #expect(tomorrow.during == MadeUpWeather.time(16, 40) && tomorrow.isWhole)
        #expect(tomorrow.high == 12.5 && tomorrow.low == -4 && tomorrow.precipitation == nil && tomorrow.wet.isEmpty)
        // In the evening the highest of the day is over.
        let evening = try #require(try weather.forecast(at: place, from: hour(11), to: hour(72)))
        #expect(evening.day(hour(11), calendar: detroit)?.high == 5)
        #expect(forecast.day(hour(100), calendar: detroit) == nil)
    }
}

struct WeatherAlertTests {
    private func hour(_ hours: Double) -> Date { MadeUpWeather.hour(hours) }
    private static func box(_ west: Double, _ south: Double, _ east: Double, _ north: Double) -> String {
        polyline([[west, south], [east, south], [east, north], [west, north], [west, south]])
    }

    @Test func onlyThoseForThePlaceAndTheTime() async throws {
        let here = Self.box(-84, 44.5, -83, 45.5)
        let weather = try await MadeUpWeather.weather {
            $0.zones = ["county/MIC007": [here], "county/MIC163": [Self.box(-83.6, 42, -82.8, 42.5)]]
            $0.alerts = [
                MadeUpWeather.alert("here", from: 2, to: 5, zones: ["county/MIC007"]),
                MadeUpWeather.alert("elsewhere", from: 2, to: 5, zones: ["county/MIC163"]),
                MadeUpWeather.alert("storm", "Tornado Warning", "Extreme", from: 3, to: 4, outline: [here]),
                MadeUpWeather.alert(
                    "open end", "Flood Warning", "Severe", from: 1, to: nil, expires: 8, outline: [here]),
                MadeUpWeather.alert("new word", "Something", "Terrible", from: 2, to: 5, outline: [here]),
                // Where it is for isn't known, so it counts everywhere.
                MadeUpWeather.alert("nowhere", from: 2, to: 5, placed: false),
                MadeUpWeather.alert("no outline", from: 2, to: 5, zones: ["county/MIC999"]),
            ]
        }
        func ids(_ from: Double, _ to: Double) throws -> [String] {
            let time = MadeUpWeather.time(from, to)
            return try #require(weather.alerts(at: MadeUpWeather.place, during: time)).map(\.id)
        }
        #expect(try ids(3.5, 3.6) == ["storm", "open end", "here", "no outline", "nowhere", "new word"])
        #expect(try ids(5, 6) == ["open end"])
        #expect(try ids(8, 9) == [])
        let open = try #require(weather.alerts?.all.first { $0.id == "open end" })
        #expect(open.to == nil && open.lastKnown == hour(8) && open.outlines.count == 1)
        #expect(weather.alerts?.all.first { $0.id == "new word" }?.severity == .unknown)
        #expect(weather.alerts?.age(at: hour(2)).isOld == false && weather.alerts?.age(at: hour(3.1)).isOld == true)
    }

    /// "No alerts" is something else than "nobody has looked".
    @Test func noAlertsAreNotTheSameAsNoAnswer() async throws {
        let time = MadeUpWeather.time(1, 2)
        #expect(try await MadeUpWeather.weather().alerts(at: MadeUpWeather.place, during: time) == [])
        let weather = try await MadeUpWeather.weather { $0.missing = [.alerts] }
        #expect(weather.alerts(at: MadeUpWeather.place, during: time) == nil)
    }
}

struct NextRainTests {
    @Test func whenItBeginsAndWhatItMayBe() async throws {
        let weather = try await MadeUpWeather.weather {
            $0.chance = { (5...6).contains($0) ? 60 : $0 == 3 ? 40 : 0 }
            $0.falls = { $0 == 5 ? "rain" : $0 == 6 ? "snow" : "none" }
            $0.thunder = { $0 == 4 ? 30 : 0 }
        }
        let forecast = try #require(
            try weather.forecast(at: MadeUpWeather.place, from: MadeUpWeather.hour(1), to: MadeUpWeather.hour(12)))
        func next(_ hours: Double, within: Double = 6) -> Date? {
            forecast.nextRain(after: MadeUpWeather.hour(hours), within: within * 3600)?.within.start
        }
        #expect(next(1.5) == MadeUpWeather.hour(5) && next(1.5, within: 2) == nil)
        // It turns into snow only an hour later.
        #expect(forecast.nextRain(after: MadeUpWeather.hour(2), within: 21600)?.kinds == [.rain])
        // It rains already, or no more.
        #expect(next(5.5) == nil && next(8) == nil)
        #expect(forecast.nextThunder(after: MadeUpWeather.hour(2), within: 21600)?.start == MadeUpWeather.hour(4))
        #expect(forecast.nextThunder(after: MadeUpWeather.hour(4.5), within: 21600) == nil)
        #expect(forecast.nextThunder(after: MadeUpWeather.hour(2), within: 3600) == nil)
    }
}

struct RainMapTests {
    @Test func whatIsOverIsNotShown() async throws {
        let map = try #require(try await MadeUpWeather.weather().rain)
        func shown(_ hours: Double) -> [String] {
            map.frames(at: MadeUpWeather.hour(hours)).map {
                "\($0.source) \(Int($0.time.timeIntervalSince(MadeUpWeather.run) / 60))"
            }
        }
        #expect(shown(1.2) == ["radar 65", "forecast 60", "forecast 120", "forecast 180"])
        #expect(shown(1.6) == ["radar 65", "forecast 120", "forecast 180"])
        #expect(shown(2.7) == ["forecast 180"])
        #expect(shown(3.6) == [])
        // Seen, but not now.
        #expect(
            !map.frames[0].age(at: MadeUpWeather.hour(1.4)).isOld
                && map.frames[0].age(at: MadeUpWeather.hour(1.5)).isOld)
        #expect(try map.pixels(of: map.frames[3]) == Data([0, 9, 0, 255, 0, 0]))
        #expect(map.age(at: MadeUpWeather.hour(7)).isOld)
    }

    @Test func aPlaceIsFoundInThePicture() async throws {
        let map = try #require(try await MadeUpWeather.weather().rain)
        let radar = map.frames[0]
        let pixels = try map.pixels(of: radar)
        func step(_ latitude: Double, _ longitude: Double) -> RainMap.Step {
            map.step(at: Coordinate(latitude: latitude, longitude: longitude), in: radar, pixels: pixels)
        }
        #expect(step(47, -87) == .heavyRain && step(47, -92) == .none && step(42, -87) == .none)
        // The middle of the picture is north of the middle in degrees, as on every map of this kind.
        #expect(step(45.05, -87) == .none && step(45.4, -87) == .heavyRain)
        // Where the radar sees nothing, and outside.
        #expect(step(42, -92) == .unseen && step(40, -87) == .unseen && step(47, -80) == .unseen)
        #expect(map.step(at: MadeUpWeather.place, in: radar, pixels: Data()) == .unseen)
    }
}
