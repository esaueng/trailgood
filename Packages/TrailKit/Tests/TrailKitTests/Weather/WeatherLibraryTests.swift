import CryptoKit
import Foundation
import Testing
import WaterKit

@testable import TrailKit

@Suite(.timeLimit(.minutes(1))) struct WeatherLibraryTests {
    private func new(_ update: WeatherLibrary.Update) throws -> Weather {
        guard case .new(let weather) = update else { throw LibraryProblem.other("\(update)") }
        return weather
    }

    @Test func itIsThereWithoutAConnection() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library()
        #expect(await library.open() == nil)
        let weather = try new(await library.update())
        #expect(await library.weather === weather)
        #expect(phone.server.asked().count == 3 && phone.files("files").count == 3 && phone.files("parts").isEmpty)
        phone.server.set { $0.isOffline = true }
        let later = phone.library(at: 60)
        let old = try #require(await later.open())
        #expect(old.published == MadeUpWeather.hour(1))
        #expect(
            try old.forecast(at: MadeUpWeather.place, from: MadeUpWeather.hour(60), to: MadeUpWeather.hour(70)) != nil)
        await #expect(throws: LibraryProblem.noConnection) { try await later.update() }
        #expect(await later.weather === old)
        #expect(try phone.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func whenItCameIsKnownAfterTheAppWasClosed() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let before = Date.now
        let cameAt = try new(await phone.library().update()).cameAt
        #expect(before <= cameAt && cameAt <= .now)
        let opened = try #require(await phone.library().open()?.cameAt)
        #expect(abs(opened.timeIntervalSince(cameAt)) < 5)
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: earlier], ofItemAtPath: phone.root.appending(path: "weather.json").path)
        #expect(await phone.library().open()?.cameAt == earlier)
    }

    @Test func onlyWhatHasChangedIsFetched() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        _ = try await phone.library().update()
        _ = phone.server.asked()
        try phone.serve {
            $0.edition = 2
            $0.published = MadeUpWeather.hour(2)
            $0.temperature = { _ in 20 }
        }
        let library = phone.library(at: 2.1)
        let weather = try new(await library.update())
        #expect(phone.server.asked().map { $0.prefix(9) } == ["forecast-"])
        let time = (MadeUpWeather.hour(3), MadeUpWeather.hour(4))
        #expect(try weather.forecast(at: MadeUpWeather.place, from: time.0, to: time.1)?.hours[0].temperature == 20)
        #expect(phone.files("files").count == 3)
    }

    @Test func whatIsNewEnoughIsLeftAlone() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        _ = try await phone.library().update()
        // Whatever is asked for now fails.
        phone.server.set { $0.isOffline = true }
        guard case .upToDate = try await phone.library(at: 1.5).update() else { return #expect(Bool(false)) }
        await #expect(throws: LibraryProblem.noConnection) { try await phone.library(at: 1.5).update(asked: true) }
        // An hour later it is worth a look, but only one: the server has nothing new.
        phone.server.set { $0.isOffline = false }
        let library = phone.library(at: 2.5)
        guard case .upToDate = try await library.update() else { return #expect(Bool(false)) }
        phone.server.set { $0.isOffline = true }
        guard case .upToDate = try await library.update() else { return #expect(Bool(false)) }
        await #expect(throws: LibraryProblem.noConnection) { try await library.update(asked: true) }
    }

    @Test func nothingIsFetchedDuringAHikeUnlessAsked() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        phone.server.set { $0.isOffline = true }
        let library = phone.library()
        await library.open(isHiking: true)
        guard case .waitsForHike = try await library.update() else { return #expect(Bool(false)) }
        phone.server.set { $0.isOffline = false }
        #expect(try new(await library.update(asked: true)).number == 1)
        await library.hikeEnded()
        try phone.serve { $0.edition = 2 }
        #expect(try new(await phone.library(at: 5).update()).number == 2)
    }

    @Test func aHikeThatBeginsStopsWhatNobodyAskedFor() async throws {
        for isAsked in [false, true] {
            let phone = try WeatherPhone(MadeUpWeather())
            phone.server.set { $0.isStuck = true }
            let library = phone.library()
            async let update = library.update()
            while await library.waiting < 1 { try await Task.sleep(for: .milliseconds(1)) }
            async let second = isAsked ? library.update(asked: true) : library.update()
            // Until the second waits too.
            while await library.waiting < 2 { try await Task.sleep(for: .milliseconds(1)) }
            await library.hikeBegan()
            phone.server.set { $0.isStuck = false }
            let ends = [try await update, try await second]
            for end in ends {
                if isAsked { _ = try new(end) } else if case .waitsForHike = end {} else { Issue.record("\(end)") }
            }
            #expect(await (library.weather == nil) == !isAsked)
        }
    }

    /// The hiker asks right after setting off, while what came by itself is still being stopped.
    @Test func askingDoesNotJoinWhatIsBeingStopped() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        phone.server.set { ($0.isStuck, $0.isDeaf) = (true, true) }
        let library = phone.library()
        async let update = library.update()
        while await library.waiting < 1 { try await Task.sleep(for: .milliseconds(1)) }
        await library.hikeBegan()
        async let asked = library.update(asked: true)
        async let second = library.update(asked: true)
        try await Task.sleep(for: .milliseconds(30))
        phone.server.set { ($0.isStuck, $0.isDeaf) = (false, false) }
        let answers = [try await asked, try await second]
        for answer in answers { #expect(try new(answer).number == 1) }
        guard case .waitsForHike = try await update else { return #expect(Bool(false)) }
        #expect(await library.weather?.number == 1)
        #expect(phone.files("parts").isEmpty && phone.files("files").count == 3)
    }

    @Test func whatCannotBeTrustedIsNotUsed() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library()
        let weather = try new(await library.update())
        // The index of the trails has a good signature too.
        let trails = try MadeUpEdition.make { $0.number = 9 }
        phone.server.set { $0.edition = trails }
        await #expect(throws: LibraryProblem.damaged(WeatherIndex.name)) { try await library.update(asked: true) }
        for (problem, change) in [
            (LibraryProblem.older, { $0.edition = 0 + 1 }),
            (.newerFormat, { ($0.edition, $0.format) = (3, 2) }),
            (.damaged(WeatherIndex.name), { ($0.edition, $0.kind) = (3, "trails") }),
            (
                .damaged(WeatherIndex.name),
                {
                    $0.edition = 3; $0.change = { $0["published"] = "today" }
                }
            ),
            (
                .damaged(WeatherIndex.name),
                {
                    $0.edition = 3
                    $0.change = { $0["rain"] = ["file": ["name": "../x", "bytes": 1, "sha256": "00"], "made": 1] }
                }
            ),
        ] as [(LibraryProblem, (inout MadeUpWeather) -> Void)] {
            if problem == .older {
                try phone.serve { $0.edition = 5 }
                _ = try new(await library.update(asked: true))
            }
            try phone.serve(change)
            await #expect(throws: problem) { try await library.update(asked: true) }
        }
        var forged = try MadeUpWeather().made()
        forged.index = try MadeUpEdition.signed(Data("{}".utf8), as: "app-1")
        phone.server.set { [forged] in $0.edition = forged }
        await #expect(throws: LibraryProblem.notSigned) { try await library.update(asked: true) }
        #expect(await library.weather?.number == 5 && weather.number == 1)
    }

    @Test func aDamagedFileNeverTakesThePlaceOfAGoodOne() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library()
        _ = try await library.update()
        try phone.serve {
            $0.edition = 2
            $0.temperature = { _ in 1 }
        }
        let name = phone.server.state.withLock { $0.edition.name("forecast") }
        // Once is put right, and twice is given up.
        phone.server.set { $0.damaged[name] = 2 }
        await #expect(throws: LibraryProblem.damaged(name)) { try await library.update(asked: true) }
        #expect(await library.weather?.number == 1)
        phone.server.set { $0.damaged[name] = 1 }
        #expect(try new(await library.update(asked: true)).number == 2)

        // Whole and signed, but nonsense: a mistake at the source.
        var wrong = try MadeUpWeather().made()
        var weather = MadeUpWeather()
        weather.edition = 3
        let grid = try weather.forecast()
        let broken = grid.prefix(grid.count - 40) + Data(repeating: 0, count: 40)
        wrong.files["forecast-0.grid"] = broken
        weather.change = {
            $0["forecast"] = [
                "file": ["name": "forecast-0.grid", "bytes": broken.count, "sha256": broken.sha256], "made": 1,
            ]
        }
        wrong.index = try weather.made().index
        phone.server.set { [wrong] in $0.edition = wrong }
        await #expect(throws: LibraryProblem.damaged("\(broken.sha256).grid")) { try await library.update(asked: true) }
        #expect(await library.weather?.number == 2)
        #expect(await phone.library().open()?.number == 2)
    }

    /// Signed and whole, but its fields don't fit together. Looking up a place in it would end the app.
    @Test(arguments: ForecastGrid.Field.allCases.filter { ![.high, .fog].contains($0) })
    func aForecastWithAFieldThatIsTooShortIsRefused(_ field: ForecastGrid.Field) async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library()
        _ = try await library.update()
        try phone.serve {
            $0.edition = 2
            $0.short = field.rawValue
        }
        await #expect(throws: LibraryProblem.self) { try await library.update(asked: true) }
        #expect(await library.weather?.number == 1)
        #expect(await phone.library().open()?.number == 1)
    }

    @Test func aForecastWhoseHeadIsWrongIsRefused() async throws {
        func change(_ name: String, _ key: String, _ value: Any?) -> (inout [[String: Any]]) -> Void {
            { fields in fields[fields.firstIndex { $0["name"] as? String == name }!][key] = value }
        }
        let backwards = Array(MadeUpWeather.hours.reversed())
        let twice = [1] + MadeUpWeather.hours.dropLast()
        let spans = MadeUpWeather.spans.map(\.0)
        for (number, wrong) in [
            change("kind", "names", nil), change("fog", "names", nil), change("kind", "names", [String]()),
            change("wind", "step", nil), change("water", "levels", [Double]()), change("temperature", "from", twice),
            change("gust", "from", backwards), change("chance", "to", spans), change("thunder", "to", spans),
            change("high", "to", [0, 24, 48]), change("clouds", "to", MadeUpWeather.hours.map { $0 + 1 }),
            change("wind", "from", MadeUpWeather.hours.map { $0 + 1 }), change("snow", "from", spans.map { $0 - 1 }),
            change("water", "delta", ["wind"]), { $0.removeAll { $0["name"] as? String == "gust" } },
        ].enumerated() {
            let phone = try WeatherPhone(MadeUpWeather())
            try phone.serve { $0.changeFields = wrong }
            let library = phone.library()
            await #expect(throws: LibraryProblem.self, "\(number)") { try await library.update() }
            #expect(await library.weather == nil)
        }
    }

    /// Working out how many tiles that makes would end the app.
    @Test func aForecastWithAnImpossibleSizeIsRefused() async throws {
        for (key, value) in [("nx", Int.max), ("ny", Int.max), ("nx", Int.min), ("tile", Int.max), ("tile", 0)] {
            let phone = try WeatherPhone(MadeUpWeather())
            try phone.serve { $0.changeHead = { $0[key] = value } }
            let library = phone.library()
            await #expect(throws: LibraryProblem.self, "\(key) \(value)") { try await library.update() }
            #expect(await library.weather == nil)
        }
    }

    /// Damaged on the phone itself: then nobody knows of alerts until they come again.
    @Test func whatWasLostComesAgain() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        _ = try await phone.library().update()
        let file = try #require(phone.files("files").first { $0.hasSuffix(".gz") })
        try Data("x".utf8).write(to: phone.root.appending(path: "files/\(file)"))
        let library = phone.library()
        let weather = try #require(await library.open())
        #expect(weather.alerts == nil && weather.forecastMade != nil)
        #expect(try new(await library.update()).alerts != nil)
    }

    /// As long as before, and it can be read, but it isn't what was signed. The rest is still good, above all the warnings.
    @Test func whatWasChangedOnThePhoneIsNotUsed() async throws {
        for part in Weather.Part.allCases {
            let phone = try WeatherPhone(MadeUpWeather())
            _ = try await phone.library().update()
            let file = try #require(await phone.library().open()?.index.parts[part]?.file)
            try phone.change(file)
            _ = phone.server.asked()
            phone.server.set { $0.isOffline = true }
            let library = phone.library(at: 1.5)
            for _ in 0..<2 {
                let weather = try #require(await library.open())
                #expect((weather.forecastMade == nil) == (part == .forecast))
                #expect((weather.rain == nil) == (part == .rain))
                #expect((weather.alerts == nil) == (part == .alerts))
                // Nothing of the rest was lost when it couldn't be fetched again.
                await #expect(throws: LibraryProblem.noConnection) { try await library.update() }
            }
            // The weather is as new as it was, but not all of it is there. So only that comes, though nobody asks for it.
            phone.server.set { $0.isOffline = false }
            let whole = try new(await phone.library(at: 1.5).update())
            #expect(phone.server.asked() == [file.name])
            #expect(whole.forecastMade != nil && whole.rain != nil && whole.alerts != nil)
            guard case .upToDate = try await phone.library(at: 1.5).update() else { return #expect(Bool(false)) }
        }
    }

    @Test func withNothingIntactThereIsNoWeather() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        _ = try await phone.library().update()
        for (_, part) in try #require(await phone.library().open()).index.parts { try phone.change(part.file) }
        #expect(await phone.library().open() == nil)
        #expect(phone.files("files").isEmpty)
    }

    /// Newer weather may have a file that is here already. That is only good if it is still the same.
    @Test func whatWasChangedWhileItIsOpenComesAgain() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library(at: 2.1)
        let alerts = try #require(try new(await library.update()).index.parts[.alerts]?.file)
        try phone.change(alerts)
        try phone.serve {
            $0.edition = 2
            $0.published = MadeUpWeather.hour(2)
        }
        _ = phone.server.asked()
        let weather = try new(await library.update(asked: true))
        #expect(weather.index.parts[.alerts]?.file == alerts)
        #expect(phone.server.asked().contains(alerts.name))
        #expect(await phone.library().open()?.alerts != nil)
    }

    @Test func aWatchTakesOnlyWhatItNeeds() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        let library = phone.library(parts: [.forecast, .alerts])
        let weather = try new(await library.update())
        #expect(weather.rain == nil && weather.alerts != nil && weather.forecastMade != nil)
        #expect(phone.server.asked().count == 2 && phone.files("files").count == 2)
    }

    @Test func aPartThatCouldNotBeMadeIsMissingAndTheOthersAreThere() async throws {
        let weather = try await MadeUpWeather.weather { $0.missing = [.forecast] }
        #expect(weather.rain != nil && weather.forecastMade == nil)
        let time = (MadeUpWeather.hour(3), MadeUpWeather.hour(4))
        #expect(try weather.forecast(at: MadeUpWeather.place, from: time.0, to: time.1) == nil)
    }

    @Test func whileTheIndexIsReplacedNothingHappens() async throws {
        let phone = try WeatherPhone(MadeUpWeather())
        phone.server.set { $0.missing = [AppIndex.name] }
        guard case .notNow = try await phone.library().update() else { return #expect(Bool(false)) }
    }

    /// Cut off at every single change to the disk, the phone has either the old weather or the new.
    @Test func aPowerCutLeavesOneOrTheOther() async throws {
        var seen: Set<Int> = []
        for changes in 0..<200 {
            let phone = try WeatherPhone(MadeUpWeather())
            _ = try await phone.library().update()
            try phone.serve {
                $0.edition = 2
                $0.temperature = { _ in 1 }
                $0.alerts = [MadeUpWeather.alert("a", from: 1, to: 2)]
            }
            let cut = PowerCut(after: changes)
            _ = try? await phone.library(at: 3, disk: cut.disk).update()
            let library = phone.library(at: 3)
            let weather = try #require(await library.open(), "\(changes)")
            try weather.check()
            seen.insert(weather.number)
            #expect(weather.alerts?.all.count == weather.number - 1)
            _ = try await library.update(asked: true)
            #expect(await library.weather?.number == 2)
            #expect(phone.files("files").count == 3 && phone.files("parts").isEmpty)
            if !cut.hasCome { return #expect(seen == [1, 2] && changes > 1) }
        }
        Issue.record("It never ended")
    }
}

@Suite(.serialized) struct WeatherRequestTests {
    /// What anyone between the phone and the server, and the server itself, can learn: that someone wants the weather of all Michigan.
    @Test func theRequestsAreTheSameForEveryone() async throws {
        let server = try await LocalServer()
        defer { server.stop() }
        var told: [[LocalServer.Request]] = []
        for place in [MadeUpWeather.place, Coordinate(latitude: 45.3, longitude: -83.1)] {
            let made = try MadeUpWeather().made()
            server.state.withLock {
                $0.files = made.files.merging([WeatherIndex.name: made.index]) { $1 }
                $0.requests = []
            }
            let store = LibraryStore(
                root: try temporaryFolder().appending(path: "Weather"), bundle: nil, keys: [MadeUpEdition.key])
            let source = WebSource(.foreground, base: server.base, index: WeatherIndex.name, parts: store.parts)
            defer { source.invalidate() }
            let library = WeatherLibrary(store: store, source: source) { MadeUpWeather.hour(1.5) }
            guard case .new(let weather) = try await library.update() else { return #expect(Bool(false)) }
            // Looking something up asks nobody.
            let time = (MadeUpWeather.hour(2), MadeUpWeather.hour(9))
            #expect(try weather.forecast(at: place, from: time.0, to: time.1) != nil)
            _ = weather.alerts(at: place, during: MadeUpWeather.time(2, 9))
            // The second time only the index, and it doesn't say what is here.
            guard case .upToDate = try await library.update(asked: true) else { return #expect(Bool(false)) }
            told.append(server.state.withLock(\.requests).sorted { $0.path < $1.path })
        }
        #expect(told[0].count == 5)
        #expect(told[0].map(\.path) == told[1].map(\.path) && told[0].map(\.headers) == told[1].map(\.headers))
        for request in told[0] {
            let known: Set = [
                "host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "cache-control",
                "pragma",
            ]
            #expect(Set(request.headers.keys).isSubset(of: known), "\(request.headers)")
            #expect(request.headers["user-agent"] == "TrailGood")
            #expect(request.path.wholeMatch(of: /\/files\/(weather-1\.json|[a-z]+-[0-9a-f]{16}\.[a-z.]+)/) != nil)
        }
    }

    @Test func itHasAPlaceOfItsOwn() {
        #expect(WebSource.weather.absoluteString == "https://data.trailgood.app/weather/")
    }
}

extension Data {
    fileprivate var sha256: String { SHA256.hash(data: self).hex }
}
