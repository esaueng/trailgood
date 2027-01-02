import CryptoKit
import Foundation
import Testing
import TrailKit
import WaterKit

/// The weather as the screens show it, from files like those of the data project.
@MainActor
struct WeatherTests {
    nonisolated static let place = Coordinate(latitude: 45, longitude: -83.5)
    /// 10 in the morning, whatever the time zone. The app writes the times of the phone.
    nonisolated static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 10))!
    nonisolated static func hour(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    /// A phone that got this weather a moment ago.
    private func forecasts(_ change: (inout TestWeather) -> Void = { _ in }) async throws -> Forecasts {
        let phone = try Phone(change)
        defer { phone.remove() }
        let forecasts = Forecasts(phone.library())
        await forecasts.look()
        #expect(forecasts.look == .isNewest)
        return forecasts
    }

    /// During a hike the first weather is news. Until it is known what is here, nothing is.
    @Test func aHikeKnowsThatThereIsNoWeather() async throws {
        let phone = try Phone { _ in }
        defer { phone.remove() }
        let forecasts = Forecasts(phone.library())
        #expect(await weather(forecasts, since: .now) == nil)
        await forecasts.open(isHiking: true)
        #expect(await weather(forecasts, since: .now) == HikeWeather())
        await forecasts.look(asked: true)
        #expect(await weather(forecasts, since: .now)?.forecast != nil)
    }

    /// What was on the page of the trail is known at the start. What came a moment later isn't, though a hike may look at the
    /// weather for the first time only then.
    @Test func aHikeKnowsWhichAlertsAreNew() async throws {
        let tornado = ("Tornado Warning", "Take shelter now.", 0, 5)
        let phone = try Phone { $0.alerts = [tornado] }
        defer { phone.remove() }
        let forecasts = Forecasts(phone.library())
        await forecasts.open(isHiking: true)
        let start = Date.now
        await forecasts.look(asked: true)
        #expect(await names(forecasts, since: start) == ["Tornado Warning"])
        #expect(await names(forecasts, since: start, known: true) == [])
        // Nobody has read it as soon as it is there.
        #expect(await names(forecasts, since: .now, known: true) == [])
        // Another hike, right before which newer weather was asked for. Only what it has besides is news.
        let next = Date.now.addingTimeInterval(10)
        try phone.serve { ($0.edition, $0.alerts) = (2, [tornado, ("Flood Warning", "Stay on high ground.", 0, 5)]) }
        await forecasts.look(asked: true)
        #expect(await names(forecasts, since: next).count == 2)
        #expect(await names(forecasts, since: next, known: true) == ["Tornado Warning"])
        #expect(await names(forecasts, since: start, known: true) == [])
        // However often newer weather is asked for on a hike, what was there at the start isn't forgotten.
        for edition in 3...5 {
            try phone.serve { ($0.edition, $0.alerts) = (edition, [tornado, ("Flood Warning", "Stay high.", 0, 5)]) }
            await forecasts.look(asked: true)
        }
        #expect(await names(forecasts, since: next, known: true) == ["Tornado Warning"])
        // The app was closed, and the hike goes on. What had come during it is still news.
        let after = Date.now.addingTimeInterval(10)
        let later = Forecasts(phone.library())
        await later.open(isHiking: true)
        #expect(await names(later, since: next, known: true) == [])
        #expect(await names(later, since: after, known: true).count == 2)
    }

    /// The page has the alerts where the trail starts. Whoever begins somewhere else hasn't seen those that hold only there.
    @Test func anAlertThatIsNotAtTheStartOfTheTrailIsNew() async throws {
        let forecasts = try await forecasts {
            $0.alerts = [("Tornado Warning", "Take shelter now.", 0, 5)]
            $0.alertsSouth = 45.05
        }
        let north = Coordinate(latitude: 45.1, longitude: -83.5)
        // Wherever the hiker is, the alert is there: they may walk into it.
        for here in [Self.place, north] {
            for (page, isNew) in [(Self.place, true), (north, false), (nil, true)] {
                let time = DateInterval(start: Self.now, duration: 3600)
                let weather = await forecasts.weather(
                    at: here, during: time, since: .now.addingTimeInterval(10), from: page)
                #expect(weather?.alerts.count == 1 && weather?.known.isEmpty == isNew)
            }
        }
    }

    private func weather(_ forecasts: Forecasts, since start: Date) async -> HikeWeather? {
        await forecasts.weather(
            at: Self.place, during: DateInterval(start: Self.now, duration: 3600), since: start, from: Self.place)
    }

    private func names(_ forecasts: Forecasts, since start: Date, known: Bool = false) async -> [String] {
        let weather = await weather(forecasts, since: start)
        return (known ? weather?.known : weather?.alerts)?.map(\.event) ?? ["no weather"]
    }

    private struct Phone {
        let root = URL.temporaryDirectory.appending(path: "Weather-\(UUID())", directoryHint: .isDirectory)
        let key = Curve25519.Signing.PrivateKey()

        init(_ change: (inout TestWeather) -> Void) throws { try serve(change) }

        func serve(_ change: (inout TestWeather) -> Void) throws {
            var weather = TestWeather(now: WeatherTests.now)
            change(&weather)
            try weather.write(to: root.appending(path: "Server"), key: key)
        }

        func library() -> WeatherLibrary {
            .forTests(
                root: root.appending(path: "Phone"), from: root.appending(path: "Server"),
                key: SigningKey(id: "test", base64: key.publicKey.rawRepresentation.base64EncodedString())!)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func line(
        from hours: Double = 0, hike: Double? = 6, _ change: (inout TestWeather) -> Void = { _ in }
    ) async throws -> String? {
        let forecasts = try await forecasts(change)
        let report = await forecasts.report(
            at: Self.place, from: Self.hour(hours), hike: hike.map { $0 * 3600 }, now: Self.now)
        return Units.$inTest.withValue(UnitsTests.miles) { report.line }
    }

    private func clock(_ hours: Double) -> String { Units.hour(Self.hour(hours)) }

    // MARK: The line

    @Test func theLineSaysWhenItRains() async throws {
        let dry = try await line()
        #expect(dry == "41°, clear")
        let later = try await line { $0.chance = { (5...7).contains($0) ? 80 : 0 } }
        #expect(later == "41°, rain from about \(clock(5)), while you’re out")
        let now = try await line { $0.chance = { $0 < 3 ? 80 : 0 } }
        #expect(now == "41°, rain until about \(clock(3))")
        let always = try await line { ($0.chance, $0.falls) = ({ _ in 80 }, { _ in "snow" }) }
        #expect(always == "41°, snow")
        // After the hike it is no matter for the hike.
        let after = try await line { $0.chance = { $0 > 8 ? 80 : 0 } }
        #expect(after == "41°, clear")
        // Without a hike nobody is out.
        let nobody = try await line(hike: nil) { $0.chance = { $0 > 8 ? 80 : 0 } }
        #expect(nobody == "41°, rain from about \(clock(9))")
    }

    @Test func theLineIsNoSurerThanTheForecast() async throws {
        let maybe = try await line { $0.chance = { $0 == 4 ? 30 : $0 == 3 ? 20 : 0 } }
        #expect(maybe == "41°, rain possible around \(clock(4)), while you’re out")
        let hardly = try await line { ($0.chance, $0.clouds) = ({ _ in 10 }, { _ in 50 }) }
        #expect(hardly == "41°, partly cloudy")
        let storm = try await line { ($0.chance, $0.thunder) = ({ $0 == 2 ? 60 : 0 }, { $0 == 3 ? 40 : 0 }) }
        #expect(
            storm == "41°, rain from about \(clock(2)), thunder possible from about \(clock(3)), while you’re out")
        let kinds = try await line { ($0.chance, $0.falls) = ({ $0 > 1 ? 60 : 0 }, { $0 > 3 ? "snow" : "rain" }) }
        #expect(kinds == "41°, rain or snow from about \(clock(2)), while you’re out")
        // After a day and a half it is known for 6 hours at a time.
        let far = try await line(from: 34, hike: 12) { $0.chance = { $0 >= 41 ? 70 : 0 } }
        #expect(far == "41°, rain likely between \(clock(41)) and \(clock(47)), while you’re out")
    }

    @Test func whatIsMissingIsSaid() async throws {
        let phone = try Phone { _ in }
        defer { phone.remove() }
        let none = Forecasts(phone.library())
        await none.open(isHiking: false)
        let empty = await none.report(at: Self.place, now: Self.now)
        #expect(empty.line == nil && empty.nothing?.hasPrefix("No weather on this iPhone yet.") == true)
        #expect(empty.hours.isEmpty && empty.from == nil && empty.alerts == nil && empty.alertsNotice == nil)
        #expect(none.rainSteps(at: Self.now).isEmpty)

        await none.look()
        let chicago = await none.report(at: Coordinate(latitude: 39, longitude: -87.6), now: Self.now)
        #expect(chicago.line == nil && chicago.nothing == "There’s no forecast for this place and time on this iPhone.")
        // The forecast ends before the hike.
        let long = await none.report(at: Self.place, from: Self.hour(68), hike: 8 * 3600, now: Self.now)
        #expect(long.line != nil && long.limit?.hasPrefix("The forecast only goes to ") == true)
        let short = await none.report(at: Self.place, hike: 3600, now: Self.now)
        #expect(short.limit == nil)
    }

    // MARK: Hour by hour

    @Test func theHours() async throws {
        let forecasts = try await forecasts {
            ($0.chance, $0.temperature) = ({ $0 == 2 ? 60 : 5 }, { 5 - Double($0) })
        }
        let report = await forecasts.report(
            at: Self.place, from: Self.now.addingTimeInterval(600), hike: 2 * 3600, now: Self.now)
        try Units.$inTest.withValue(UnitsTests.kilometers) {
            let hours = report.hours
            #expect(hours.count == 13 && hours.map(\.title).prefix(3) == ["Now", clock(1), clock(2)])
            #expect(hours.map(\.temperature).prefix(7) == ["5°", "4°", "3°", "2°", "1°", "0°", "-1°"])
            #expect(hours.map(\.isDuringHike).prefix(4) == [true, true, true, false])
            #expect(hours.map(\.chance).prefix(3) == [nil, nil, "60%"])
            #expect(hours[2].symbol == "cloud.rain" && hours[0].symbol == "sun.max")
            #expect(hours[2].spoken == "\(clock(2)), 3 degrees, rain, 60% chance of rain, while you’re out")
            let night = try #require(hours.first { Self.isNight($0.id) })
            #expect(night.symbol == "moon.stars")
        }
        // The same report in other units.
        Units.$inTest.withValue(UnitsTests.miles) { #expect(report.hours[0].temperature == "41°") }
    }

    private static func isNight(_ time: Date) -> Bool { WeatherReport.isNight(time, at: place) }

    // MARK: How old it is

    @Test func itSaysFromWhenItIs() async throws {
        let new = try await forecasts().report(at: Self.place, now: Self.now)
        #expect(new.from?.text == "Forecast from \(clock(-1))" && new.from?.isOld == false && new.alertsNotice == nil)
        let old = try await forecasts { $0.hoursOld = 13 }.report(at: Self.place, now: Self.now)
        #expect(old.from?.text == "Old forecast, from \(clock(-14)) yesterday" && old.from?.isOld == true)
        #expect(old.line?.hasSuffix("°, clear") == true)
        #expect(old.alertsNotice?.contains("There may be new ones.") == true)
        #expect(WeatherReport.credit == "Made from NOAA data")
    }

    // MARK: Alerts

    @Test func alertsAreWordForWord() async throws {
        let text = "* WHAT...West winds 20 to 30 mph with gusts up to 50 mph expected."
        let forecasts = try await forecasts {
            $0.alerts = [
                ("Wind Advisory", text, 2, 6), ("Winter Storm Warning", "* WHAT...Heavy snow expected.", 30, 40),
            ]
        }
        let hike = await forecasts.report(at: Self.place, hike: 3 * 3600, now: Self.now)
        let alerts = try #require(hike.alerts)
        #expect(alerts.map(\.event) == ["Wind Advisory"] && alerts.first?.text == text)
        #expect(alerts.first?.said.hasPrefix("From NWS Gaylord MI, sent October 5 at ") == true)
        #expect(alerts.first?.placeNotice == nil)
        // It holds only after this one.
        let short = await forecasts.report(at: Self.place, hike: 3600, now: Self.now)
        #expect(short.alerts == [])
    }

    @Test func alertsSayWhenTheyHold() async throws {
        let forecasts = try await forecasts {
            $0.alerts = [("Wind Advisory", "* WHAT...West winds.", -1, 6), ("Flood Watch", "* WHAT...Flooding.", 2, 26)]
        }
        let report = await forecasts.report(at: Self.place, now: Self.now)
        let when = Dictionary(uniqueKeysWithValues: (report.alerts ?? []).map { ($0.event, $0.when(at: Self.now)) })
        #expect(when["Wind Advisory"] == "Until \(clock(6))")
        #expect(when["Flood Watch"] == "From \(clock(2)) until \(clock(26)) tomorrow")
    }

    // MARK: The dark

    @Test func itSaysWhenAWalkWouldEndInTheDark() throws {
        let light = try #require(Daylight(on: Self.now, at: Self.place)).lastLight
        func text(_ hoursBefore: Double, walk: Double?) -> DaylightText? {
            DaylightText(
                at: Self.place, now: light.addingTimeInterval(-hoursBefore * 3600),
                time: walk.map { $0 * 3600 })
        }
        let late = try #require(text(2, walk: 3))
        #expect(late.warning == "The walk takes about 3\u{00A0}hours, so it would end in the dark." && !late.isDark)
        #expect(late.text.hasPrefix("Dark at about ") && late.text.hasSuffix(" That leaves 2\u{00A0}hours."))
        #expect(text(4, walk: 3)?.warning == nil && text(2, walk: nil)?.warning == nil)
        let night = try #require(text(-1, walk: 3))
        #expect(night.isDark && night.warning == nil && night.text.hasPrefix("It’s dark now. It gets light at about "))
    }

    // MARK: The rain map

    @Test func theRainMap() async throws {
        let forecasts = try await forecasts { weather in
            weather.rain = { hour, isWest in isWest ? 0 : hour == 0 ? 255 : hour == 2 ? 3 : 1 }
        }
        let steps = forecasts.rainSteps(at: Self.now)
        #expect(
            steps.count == 13 && steps[0].isRadar
                && steps[0].title == "Radar, \(Units.clock(Self.now.timeIntervalSince1970))")
        #expect(steps[1].title == clock(1) && !steps[1].isRadar)
        #expect(forecasts.rainForecast(at: Self.now)?.text == "Forecast from \(clock(-1))")
        let west = Coordinate(latitude: 45, longitude: -88)
        let radar = try #require(await forecasts.picture(of: steps[0], isDark: false))
        let seen = "where you are, seen at \(Units.clock(Self.now.timeIntervalSince1970))"
        #expect(radar.words(at: Self.place) == "Not known \(seen)" && radar.words(at: west) == "Dry \(seen)")
        let light = try #require(await forecasts.picture(of: steps[1], isDark: false))
        #expect(
            light.words(at: Self.place) == "Light rain where you are" && light.words(at: west) == "Dry where you are")
        let heavy = try #require(await forecasts.picture(of: steps[2], isDark: true))
        #expect(heavy.words(at: Self.place) == "Heavy rain where you are")
        #expect(heavy.words(at: Self.place, "at Cedar Run") == "Heavy rain at Cedar Run")
        #expect(heavy.words(at: Coordinate(latitude: 30, longitude: -88)) == "Not known where you are")
        // It lies where the file says, with nothing in the west and the color of heavy rain in the east.
        #expect(
            heavy.corners.map(\.latitude) == [49, 49, 41, 41] && heavy.corners.map(\.longitude) == [-92, -81, -81, -92])
        let bytes = try #require(heavy.image.dataProvider?.data) as Data
        #expect(heavy.image.width == 88 && heavy.image.height == 96 && bytes[3] == 0)
        // All of its color over all of Michigan, in each of the points there, and less and less to the edge of the picture.
        let (nw, se) = (MapPose.flat(heavy.corners[0]), MapPose.flat(heavy.corners[2]))
        func point(_ place: Coordinate) -> (x: Double, y: Double) {
            let flat = MapPose.flat(place)
            return ((flat.x - nw.x) / (se.x - nw.x) * 88, (flat.y - nw.y) / (se.y - nw.y) * 96)
        }
        let (low, high) = (point(Michigan.sw), point(Michigan.ne))
        func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * 88 + x) * 4 + 3]) }
        let columns = Int(low.x.rounded(.up))..<Int(high.x)
        let rows = Int(high.y.rounded(.up))..<Int(low.y)
        #expect(columns.count > 60 && rows.count > 75)
        let wet = columns.filter { alpha($0, 48) > 0 }
        #expect(wet.count > 30 && wet.last == columns.last)
        for y in rows {
            #expect(wet.allSatisfy { alpha($0, y) == 225 && bytes[(y * 88 + $0) * 4] == 195 }, "row \(y)")
        }
        let east = (columns.upperBound..<88).map { alpha($0, 48) }
        #expect(east.count > 5 && east.last == 0 && zip(east, east.dropFirst()).allSatisfy { $0 >= $1 })
        let north = (0..<rows.lowerBound).map { alpha(80, $0) }
        #expect(north.first == 0 && zip(north, north.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(alpha(80, 95) == 0)
        // Hours that are over aren't shown.
        #expect(forecasts.rainSteps(at: Self.hour(3)).first?.title == clock(3))
    }

    // MARK: When it is asked for

    @Test func nothingIsAskedForDuringAHikeUnlessTheHikerWantsIt() async throws {
        let phone = try Phone { _ in }
        defer { phone.remove() }
        let forecasts = Forecasts(phone.library())
        await forecasts.open(isHiking: true)
        await forecasts.look()
        #expect(forecasts.look == .waitsForHike && forecasts.weather == nil)
        await forecasts.look(asked: true)
        #expect(forecasts.look == .isNewest && forecasts.weather != nil)
        // It is there the next time without asking.
        let next = Forecasts(phone.library())
        await next.open(isHiking: false)
        #expect(next.weather != nil && next.look == .idle)
    }

    @Test func aServerWithoutWeatherIsNoFault() async throws {
        let phone = try Phone { _ in }
        phone.remove()
        let forecasts = Forecasts(phone.library())
        await forecasts.look()
        #expect(forecasts.look == .idle && forecasts.weather == nil)
        await forecasts.look(asked: true)
        #expect(forecasts.look == .failed("There’s no newer weather right now. Try again later."))
        try FileManager.default.createDirectory(
            at: phone.root.appending(path: "Server"), withIntermediateDirectories: true)
        try Data().write(to: phone.root.appending(path: "Server/offline"))
        await forecasts.look(asked: true)
        #expect(
            forecasts.look == .failed("There’s no connection right now. TrailGood tries again when you open it."))
        phone.remove()
    }
}
