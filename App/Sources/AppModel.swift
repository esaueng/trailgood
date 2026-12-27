import Foundation
import Observation
import TrailKit
import UIKit

@MainActor @Observable
final class AppModel {
    enum State {
        case opening
        case ready(OfflinePack)
        case failed(String)
    }

    private(set) var state = State.opening
    private(set) var recordings: [HikeRecording] = []
    /// The hikes of the pack, the nearest first, and from where. Each screen decides when to show a new order.
    private(set) var nearby: (hikes: [Nearby], place: Coordinate?) = ([], nil)
    /// The hike being followed.
    var session: HikeSession?
    /// A hike that was never ended, from too long ago to go on without asking.
    var forgotten: HikeRecording?
    /// Why a hike could not start or be deleted, for an alert.
    var problem: String?

    enum Screen: Hashable { case find, mine, search }
    /// What is open in My hikes.
    enum Mine: Hashable { case hike(HikeRecording), route(Route.ID), opened }
    /// A route from a file, not saved yet.
    struct Opened {
        var plan: RoutePlan
        /// Only the longest line of the file is used.
        var hasMore: Bool
    }

    var screen = Screen.find
    var mine: [Mine] = []
    /// What My hikes opens once it is on screen.
    private(set) var next: Mine?
    /// The trails of all hikes. Nil until they are joined, a moment after the pack has opened.
    private(set) var network: TrailNetwork?
    /// The saved routes, each checked against the closures of this pack. Newest first.
    private(set) var routes: [RoutePlan] = []
    /// Until then nothing may say that there are none.
    private(set) var hasReadRoutes = false
    /// How often the routes were read or changed. Only the last reading counts, as an earlier one can end after it.
    private var readings = 0
    private(set) var opened: Opened?
    /// A file that came before the trails were ready.
    private var waiting: URL?
    /// Where the saved hikes went that were on screen. A saved hike doesn't change.
    private var walked: [HikeRecording.ID: [[Coordinate]]] = [:]
    private var joining: Task<TrailNetwork, Never>?
    private var openingRoutes: Task<Void, Never>?

    let whereabouts = Whereabouts()
    let store: HikeStore
    /// Copies of finished hikes in Apple Health, if the hiker wants them.
    let health: HealthHikes
    /// How fast the hiker usually is.
    let paces: Paces
    private let routeStore = RouteStore(
        root: URL.applicationSupportDirectory.appending(path: "Routes", directoryHint: .isDirectory))

    init() {
        store = HikeStore(root: URL.applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory))
        health = HealthHikes(store: store)
        paces = Paces(hikes: store)
        health.onSaved = { [weak self] in self?.readHikes() }
    }

    func open() async {
        guard case .opening = state else { return }
        do {
            let pack = try await Self.openPack()
            // Before anything for the screens, so that no fix is lost, and before the list shows, so that a tap on another
            // hike cannot get in the way.
            await resumeUnfinished(in: pack)
            nearby = (await Self.sorted(pack.hikes, from: nil), nil)
            let look = UIScreen.main.traitCollection
            let dark = Colors.current.isDark ?? (look.userInterfaceStyle == .dark)
            // On a hike nobody sees the lists.
            if session == nil { await SmallMaps.shared.open(pack, scale: look.displayScale, dark: dark) }
            state = .ready(pack)
            if session == nil {
                SmallMaps.shared.drawAhead(nearby.hikes.map(\.hike), of: pack, scale: look.displayScale, dark: dark)
            }
            // After what is on screen: nobody waits for the trails to be joined until they build a route.
            openingRoutes = Task(priority: .utility) { await openRoutes(in: pack) }
        } catch {
            // Saved hikes do not need the pack.
            reload()
            state = .failed(error.localizedDescription)
        }
    }

    /// Sorts the hikes from where the hiker is now.
    func sortHikes() async {
        guard case .ready(let pack) = state, let place = whereabouts.place, place != nearby.place else { return }
        let hikes = await Self.sorted(pack.hikes, from: place)
        // Only the last place counts.
        if !Task.isCancelled { nearby = (hikes, place) }
    }

    /// Goes over every point of every trail, so off the main thread.
    @concurrent
    private static func sorted(_ hikes: [Hike], from place: Coordinate?) async -> [Nearby] { hikes.sorted(from: place) }

    func start(_ hike: Hike) async {
        guard session == nil else { return }
        do {
            var hike = hike
            if let route = hike.route {
                // Once more against the closures, right before anyone is led along it.
                guard let plan = await plan(route), plan.isReady else {
                    problem = "This route can’t be walked now. Open it in My hikes to see why."
                    return
                }
                hike = plan.hike
            }
            let isThere = whereabouts.isTooFar(from: hike) == false
            session = try await HikeSession.start(hike, isThere: isThere, pace: paces.pace, store: store)
        } catch is CancellationError {
            // The hiker has gone back.
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
    }

    func goOn(with recording: HikeRecording) async {
        guard session == nil, case .ready(let pack) = state, let hike = await hike(of: recording, in: pack) else {
            return
        }
        do {
            session = try await HikeSession.resume(recording, hike: hike, store: store)
        } catch {
            problem = "Couldn’t go on with your hike. \(error.localizedDescription)"
        }
    }

    /// Ends and saves a hike that does not go on.
    func finish(_ recording: HikeRecording) {
        do {
            try store.close(recording)
        } catch {
            problem = "Couldn’t save your hike on \(recording.hikeName). \(error.localizedDescription)"
        }
        reload()
    }

    /// Ends the hike without keeping it.
    func discard(_ session: HikeSession) {
        do {
            try session.discard()
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        close()
    }

    func close() {
        session = nil
        reload()
    }

    func delete(_ recording: HikeRecording, alsoFromHealth: Bool = false) {
        do {
            try store.delete(recording, alsoFromHealth: alsoFromHealth)
            walked[recording.id] = nil
            SmallMaps.shared.forget(recording.id)
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        reload()
    }

    /// False when it is still there: once it is deleted here, nobody could try again to remove it from Apple Health. One that
    /// the watch saved there is deleted here all the same, as trying again may never help.
    func deleteAlsoFromHealth(_ recording: HikeRecording) async -> Bool {
        if recording.isWorkoutOfWatch == true, let workout = recording.healthWorkout {
            let isRemoved = (try? await health.remove(workout)) == true
            delete(recording, alsoFromHealth: true)
            if !isRemoved, problem == nil {
                problem =
                    "TrailGood couldn’t remove this hike from Apple Health, as your Apple Watch saved it there. If you still see it there, delete it in the Health app."
            }
            return true
        }
        do {
            if let workout = recording.healthWorkout, try await !health.remove(workout) {
                problem =
                    "TrailGood didn’t find this hike among those it saved in Apple Health. If you still see it there, delete it in the Health app."
            }
        } catch {
            problem =
                "This hike couldn’t be removed from Apple Health, so it’s still in TrailGood too. Check in Settings that TrailGood may add hikes there, then try again."
            return false
        }
        delete(recording, alsoFromHealth: true)
        return true
    }

    /// Where the hiker went, for a map. Empty when nothing usable was recorded.
    func lines(of recording: HikeRecording) async -> [[Coordinate]] {
        if let lines = walked[recording.id] { return lines }
        guard let lines = try? await Self.readLines(of: recording, in: store) else { return [] }
        // Not of one that was deleted meanwhile.
        if recordings.contains(where: { $0.id == recording.id }) { walked[recording.id] = lines }
        return lines
    }

    /// The same when it was read before, so that a map can have it from its first frame.
    func knownLines(of recording: HikeRecording) -> [[Coordinate]]? { walked[recording.id] }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func readLines(of recording: HikeRecording, in store: HikeStore) async throws -> [[Coordinate]] {
        try store.lines(of: recording)
    }

    /// Also when a hike has come from the watch.
    func reload() {
        readHikes()
        paces.update()
        health.saveWaiting()
    }

    private func readHikes() { recordings = store.all().filter { $0.endedAt != nil } }

    // MARK: Routes

    /// The hike a recording is on. With a route it is the trails around that, and without the route when a newer pack
    /// has something closed on it.
    private func hike(of recording: HikeRecording, in pack: OfflinePack) async -> Hike? {
        guard let route = recording.route else { return pack.hikes.first { $0.id == recording.hikeID } }
        await joinTrails(of: pack)
        guard let plan = await plan(route), !plan.along.isEmpty else {
            return pack.hikes.first { $0.id == recording.hikeID }
        }
        return plan.hike
    }

    /// For a screen that shows the routes or builds one. Whoever waits lends the work their priority, so that it isn't
    /// done in the background any more.
    func hurryRoutes() async { await openingRoutes?.value }

    private func joinTrails(of pack: OfflinePack) async {
        guard network == nil else { return }
        let task = joining ?? Task(priority: .utility) { await Self.join(pack.hikes) }
        joining = task
        let joined = await task.value
        if network == nil { (network, joining) = (joined, nil) }
    }

    private func openRoutes(in pack: OfflinePack) async {
        await joinTrails(of: pack)
        // What was shared last time has been read by now.
        try? FileManager.default.removeItem(at: SharedRoute.folder)
        #if DEBUG
            // A UI test looks at the screens until then.
            try? await Task.sleep(for: .seconds(UserDefaults.standard.double(forKey: "routesWait")))
        #endif
        await loadRoutes()
        if let file = waiting {
            waiting = nil
            await open(file)
        }
    }

    private func loadRoutes() async {
        guard let network else { return }
        readings += 1
        let reading = readings
        let plans = await Self.plans(for: routeStore.all(), on: network)
        guard reading == readings else { return }
        (routes, hasReadRoutes) = (plans, true)
    }

    func plan(_ route: Route) async -> RoutePlan? {
        guard let network else { return nil }
        return await Self.plans(for: [route], on: network).first
    }

    /// Saves a new route, or a changed one in place of the old. False when that fails.
    func save(_ route: Route) async -> Bool {
        do {
            try routeStore.save(route)
        } catch {
            problem = "Couldn’t save the route. \(error.localizedDescription)"
            return false
        }
        await loadRoutes()
        return true
    }

    func delete(_ route: Route) {
        do {
            try routeStore.delete(route)
            mine = []
            routes.removeAll { $0.id == route.id }
            readings += 1
            Task { await loadRoutes() }
        } catch {
            problem = "Couldn’t delete the route. \(error.localizedDescription)"
        }
    }

    /// As it was saved, before it was fitted to today's trails.
    func savedRoute(_ id: Route.ID) -> Route? { routeStore.all().first { $0.id == id } }

    /// Opens it in My hikes. Not while something covers the screen: SwiftUI then shows an empty page.
    func show(_ mine: Mine) { (screen, next) = (.mine, mine) }

    func showNext() {
        guard let next else { return }
        (mine, self.next) = ([next], nil)
        if next != .opened { opened = nil }
    }

    func suggestedName(for line: [Coordinate], on hike: Hike?) -> String {
        Route.suggestedName(for: line, on: hike?.name, not: routes.map(\.route.name))
    }

    /// Opens a route from a file, such as one a friend has sent. It is only saved when the hiker says so.
    func open(_ url: URL) async {
        guard network != nil else {
            waiting = url
            return await hurryRoutes()
        }
        do {
            let file = try await Self.read(url)
            guard
                var plan = await plan(Route(name: file.name, savedAt: Date.now.timeIntervalSince1970, line: file.line))
            else { return }
            if plan.route.name.isEmpty { plan.name(suggestedName(for: plan.route.line, on: plan.along.first)) }
            opened = Opened(plan: plan, hasMore: file.hasMore)
            show(.opened)
        } catch {
            problem =
                switch error as? RouteFile.Problem {
                case .tooLarge: "This file is too large to be a route."
                case .noLine: "There’s no route in this file, only single places."
                case .unreadable, nil: "This file can’t be read. TrailGood opens routes as GPX files."
                }
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> RouteFile.Opened {
        let isOutside = url.startAccessingSecurityScopedResource()
        defer {
            if isOutside { url.stopAccessingSecurityScopedResource() }
            // iOS puts a copy there for the app, and leaves it.
            if url.deletingLastPathComponent().lastPathComponent == "Inbox" {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return try RouteFile.open(url)
    }

    @concurrent
    private static func join(_ hikes: [Hike]) async -> TrailNetwork { TrailNetwork(hikes: hikes) }

    @concurrent
    private static func plans(for routes: [Route], on network: TrailNetwork) async -> [RoutePlan] {
        routes.map(network.plan)
    }

    /// Goes on with a hike the app was following when it was closed or the phone ran out of power. After more
    /// than a short while the hiker may be at home, so the app asks first. One that can’t go on, such as when a
    /// newer pack no longer has it, is kept in My hikes.
    private func resumeUnfinished(in pack: OfflinePack) async {
        for unfinished in store.all() where unfinished.endedAt == nil {
            if session == nil, forgotten == nil, let hike = await hike(of: unfinished, in: pack) {
                if (try? await Self.isRecent(unfinished, in: store)) != true {
                    forgotten = unfinished
                    continue
                }
                session = try? await HikeSession.resume(unfinished, hike: hike, store: store)
                if session != nil { continue }
            }
            finish(unfinished)
        }
        reload()
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func isRecent(_ recording: HikeRecording, in store: HikeStore) async throws -> Bool {
        try store.isRecent(recording, at: Date.now.timeIntervalSince1970)
    }

    @concurrent
    private static func openPack() async throws -> OfflinePack {
        guard let zip = Bundle.main.url(forResource: "northeast-michigan", withExtension: "zip") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var root = URL.applicationSupportDirectory.appending(path: "Packs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The pack comes with the app, so a backup would only repeat it.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return try OfflinePack.install(zip: zip, in: root)
    }
}
