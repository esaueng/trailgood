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
        phone.server.set { ($0.isStuck, $0.onlyOnWiFi) = (true, onlyOnWiFi) }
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
            $0.onlyOnWiFi = onlyOnWiFi
            $0.turns += 1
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

    /// The same moment, in any order.
    @Test func mapsAskedForWithTheSwitchKeepToIt() async throws {
        for _ in 0..<50 {
            let phone = try phone(onlyOnWiFi: false)
            let library = try await open(phone)
            try await withThrowingTaskGroup { group in
                for region in ["east", "west"] { group.addTask { try await library.getMap(of: region) } }
                group.addTask {
                    turn(phone, onlyOnWiFi: true)
                    await library.cellularChanged()
                }
                try await group.waitForAll()
            }
            #expect(try await underWay(phone) == [false])
            #expect(despiteTheSwitch(phone).isEmpty)
            for region in ["east", "west"] { try await library.cancelMap(of: region) }
        }
    }

    @Test func theSwitchCanGoOffAndOnAtOnce() async throws {
        for _ in 0..<50 {
            let phone = try phone(onlyOnWiFi: true)
            let library = try await open(phone)
            try await library.getMap(of: "east")
            await withTaskGroup { group in
                turn(phone, onlyOnWiFi: false)
                group.addTask { await library.cellularChanged() }
                group.addTask {
                    try? await library.pauseMap(of: "east")
                    try? await library.getMap(of: "east")
                }
                await Task.yield()
                turn(phone, onlyOnWiFi: true)
                group.addTask { await library.cellularChanged() }
            }
            #expect(try await underWay(phone) == [false])
            #expect(despiteTheSwitch(phone).isEmpty)
            try await library.cancelMap(of: "east")
        }
    }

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
        turn(phone, onlyOnWiFi: false)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [true])
        turn(phone, onlyOnWiFi: true)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [false])
        try await library.pauseMap(of: "east")
        library = try await open(phone)
        #expect(await library.map(of: "east")?.usesCellular == false)
    }

    @Test func itAlsoEndsWhenThatCannotBeSaved() async throws {
        let phone = try phone(onlyOnWiFi: true)
        let isFull = Mutex(false)
        let library = try await open(
            phone, disk: Disk { if isFull.withLock({ $0 }) { throw POSIXError(.ENOSPC) } })
        try await library.getMap(of: "east", onCellular: true)
        #expect(try await underWay(phone) == [true])
        isFull.withLock { $0 = true }
        turn(phone, onlyOnWiFi: false)
        await library.cellularChanged()
        turn(phone, onlyOnWiFi: true)
        await library.cellularChanged()
        #expect(try await underWay(phone) == [false])
        #expect(await library.map(of: "east")?.usesCellular == false)
        isFull.withLock { $0 = false }
        try await library.cancelMap(of: "east")
    }
}
