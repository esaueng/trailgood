import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// "Only on Wi-Fi", and "Use cellular now" for one map. Whether a request was wrong doesn't depend on who is faster: the
/// server looks at the switch before and after the request asks.
@Suite(.timeLimit(.minutes(2))) struct CellularTests {
    /// Nothing comes, so that requests stay under way.
    private func phone(onlyOnWiFi: Bool) throws -> Phone {
        let phone = try Phone(.make())
        phone.server.set { ($0.isStuck, $0.rule.onlyOnWiFi) = (true, onlyOnWiFi) }
        return phone
    }

    private func open(_ phone: Phone, disk: Disk = Disk()) async throws -> Library {
        let library = phone.library(disk: disk)
        _ = try await library.open(isHiking: false)
        return library
    }

    /// Whether the requests under way may use cellular, once there are some.
    private func underWay(_ phone: Phone) async throws -> Set<Bool> {
        while true {
            let requests = phone.server.state.withLock { Set($0.underWay.values) }
            if !requests.isEmpty { return requests }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func despiteTheSwitch(_ phone: Phone) -> [String] { phone.server.state.withLock(\.despiteTheSwitch) }

    private func turn(_ phone: Phone, onlyOnWiFi: Bool) {
        phone.server.set {
            if onlyOnWiFi { $0.rule.timesTurnedOn += 1 }
            $0.rule.onlyOnWiFi = onlyOnWiFi
        }
    }

    /// What is under way over cellular stops, and all still comes.
    @Test func aRunningMapFollowsTheSwitch() async throws {
        let phone = try phone(onlyOnWiFi: false)
        let library = try await open(phone)
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [true])
        #expect(await library.map(of: "east")?.usesCellular == true)
        turn(phone, onlyOnWiFi: true)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [false])
        #expect(await library.map(of: "east")?.usesCellular == false)
        turn(phone, onlyOnWiFi: false)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [true])
        #expect(despiteTheSwitch(phone).isEmpty)
        // Also those that iOS still has from before, for maps that wait for their turn.
        #expect(phone.server.state.withLock(\.stopsOfUnwaited) == 2)
        phone.server.set { $0.isStuck = false }
        #expect(await library.rest()["east"]?.files != nil)
    }

    /// Before the library is told, which takes a moment.
    @Test func eachRequestOfARunningMapAsksAnew() async throws {
        let phone = try phone(onlyOnWiFi: false)
        let library = try await open(phone)
        try await library.getMap(of: "east")
        func wait(for requests: Int) async throws {
            while phone.server.state.withLock(\.requests) < requests { try await Task.sleep(for: .milliseconds(2)) }
        }
        try await wait(for: 2)
        turn(phone, onlyOnWiFi: true)
        // Both come, one of them damaged, so that it is asked for again.
        phone.server.set { state in
            state.damaged = [state.edition.name("terrain-east"): 1]
            (state.isStuck, state.piecesUntilStuck) = (false, 2)
        }
        try await wait(for: 3)
        #expect(despiteTheSwitch(phone).isEmpty)
        try await library.cancelMap(of: "east")
    }

    @Test func aPausedMapGoesOnAsTheSwitchSaysThen() async throws {
        let phone = try phone(onlyOnWiFi: false)
        let library = try await open(phone)
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [true])
        try await library.pauseMap(of: "east")
        turn(phone, onlyOnWiFi: true)
        // "Go on" can get here first.
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [false])
        try await library.pauseMap(of: "east")
        await library.cellularChanged()
        #expect(await library.map(of: "east")?.download == .paused(received: 0))
        #expect(phone.server.state.withLock(\.underWay).isEmpty && despiteTheSwitch(phone).isEmpty)
    }

    enum Step { case getEast, getWest, turnOn, tell }

    /// "Get all" and the switch in the same moment: the library can hear of them in any order.
    @Test(arguments: [
        [Step.getEast, .getWest, .turnOn, .tell], [.getEast, .turnOn, .getWest, .tell],
        [.getEast, .turnOn, .tell, .getWest], [.turnOn, .getEast, .getWest, .tell],
        [.turnOn, .getEast, .tell, .getWest], [.turnOn, .tell, .getEast, .getWest],
    ])
    func mapsAskedForWithTheSwitchKeepToIt(steps: [Step]) async throws {
        let phone = try phone(onlyOnWiFi: false)
        let library = try await open(phone)
        for step in steps {
            switch step {
            case .getEast: try await library.getMap(of: "east")
            case .getWest: try await library.getMap(of: "west")
            case .turnOn: turn(phone, onlyOnWiFi: true)
            case .tell: await library.cellularChanged()
            }
        }
        #expect(try await underWay(phone) == [false])
        #expect(despiteTheSwitch(phone).isEmpty)
        for region in ["east", "west"] { try await library.cancelMap(of: region) }
    }

    /// The library hears of both turns only after the second.
    @Test func theSwitchCanGoOffAndOnAtOnce() async throws {
        let phone = try phone(onlyOnWiFi: true)
        let library = try await open(phone)
        turn(phone, onlyOnWiFi: false)
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [true])
        turn(phone, onlyOnWiFi: true)
        for _ in 0..<2 {
            await library.cellularChanged()
            #expect(try await underWay(phone) == [false])
        }
        #expect(despiteTheSwitch(phone).isEmpty)
        try await library.cancelMap(of: "east")
    }

    // MARK: "Use cellular now"

    @Test func whatWasSaidForOneMapLastsUntilTheSwitchIsTurnedOn() async throws {
        let phone = try phone(onlyOnWiFi: true)
        var library = try await open(phone)
        try await library.getMap(of: "east", onCellular: true)
        #expect(try await underWay(phone) == [true])
        #expect(await library.map(of: "east")?.usesCellular == true)
        try await library.pauseMap(of: "east")
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [true])
        try await library.pauseMap(of: "east")
        // The app is opened again.
        library = try await open(phone)
        #expect(await library.map(of: "east")?.usesCellular == true)
        try await library.getMap(of: "east")
        #expect(try await underWay(phone) == [true])
        // Off and on before the library hears of any of it.
        turn(phone, onlyOnWiFi: false)
        turn(phone, onlyOnWiFi: true)
        #expect(await library.map(of: "east")?.usesCellular == false)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [false])
        // It can be said again.
        try await library.getMap(of: "east", onCellular: true)
        #expect(try await underWay(phone) == [true])
        try await library.cancelMap(of: "east")
    }

    /// It was said before the switch was turned on, and the library hears of it after that.
    @Test func whatWasSaidBeforeTheSwitchDoesNotCountAfterIt() async throws {
        let phone = try phone(onlyOnWiFi: true)
        let library = try await open(phone)
        let saidAt = phone.server.state.withLock(\.rule.timesTurnedOn)
        turn(phone, onlyOnWiFi: true)
        try await library.getMap(of: "east", cellularSaidAt: saidAt)
        #expect(try await underWay(phone) == [false])
        try await library.cancelMap(of: "east")
    }

    @Test func itAlsoEndsWhenNothingCanBeSaved() async throws {
        let phone = try phone(onlyOnWiFi: true)
        let isFull = Mutex(false)
        let disk = Disk { if isFull.withLock({ $0 }) { throw POSIXError(.ENOSPC) } }
        var library = try await open(phone, disk: disk)
        try await library.getMap(of: "east", onCellular: true)
        #expect(try await underWay(phone) == [true])
        isFull.withLock { $0 = true }
        turn(phone, onlyOnWiFi: false)
        turn(phone, onlyOnWiFi: true)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [false])
        await library.hikeBegan(in: [])
        // Nor does it come back with the next launch.
        library = try await open(phone, disk: disk)
        #expect(await library.map(of: "east")?.usesCellular == false)
        #expect(try await underWay(phone) == [false])
        await library.hikeBegan(in: [])
    }

    /// iOS can still have requests of both, and one of the maps waits for its turn.
    @Test func whatGoesOnAtLaunchKeepsToWhatHoldsThen() async throws {
        let phone = try phone(onlyOnWiFi: true)
        var library = try await open(phone)
        try await library.getMap(of: "east", onCellular: true)
        try await library.getMap(of: "west")
        for region in ["east", "west"] { try await library.pauseMap(of: region) }
        func allowed() -> [String: Set<Bool>] {
            Dictionary(grouping: phone.server.state.withLock(\.goesOnWith) ?? [:]) { String($0.key.prefix(4)) }
                .mapValues { Set($0.map(\.value)) }
        }
        library = try await open(phone)
        #expect(allowed() == ["east": [true], "west": [false]])
        turn(phone, onlyOnWiFi: false)
        library = try await open(phone)
        #expect(allowed() == ["east": [true], "west": [true]])
        turn(phone, onlyOnWiFi: true)
        library = try await open(phone)
        #expect(allowed() == ["east": [false], "west": [false]])
        for region in ["east", "west"] { try await library.cancelMap(of: region) }
    }

    /// Earlier versions wrote down what the switch said then, for each map.
    @Test func whatAnEarlierVersionKeptIsNoUseCellularNow() async throws {
        let phone = try phone(onlyOnWiFi: true)
        try phone.store.prepare()
        try Data(#"{"east":{"isPaused":false,"onCellular":true}}"#.utf8).write(
            to: phone.root.appending(path: "downloads.json"))
        let library = try await open(phone)
        #expect(try await underWay(phone) == [false])
        #expect(await library.map(of: "east")?.usesCellular == false)
        try await library.cancelMap(of: "east")
    }
}
