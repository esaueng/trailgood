import Foundation
import Observation
import TrailKit

/// The hiker's own routes and favorites, as the iPhone has sent them. The watch shows them and changes nothing.
///
/// A route is kept as a line, so each is fitted to the trails and closures of the edition in use before anything is said about
/// it, with the same rules as on the iPhone.
@MainActor @Observable
final class OwnTrails {
    /// What a list says about a route. Its plan has all trails around it, and an app on a watch gets little memory.
    struct Glance: Equatable {
        /// What it is about. With anything else it doesn't hold any more.
        struct Subject: Hashable {
            var route: Route
            var edition: Int
        }

        let subject: Subject
        let length: Double
        let climb: Climb?
        let kindLine: String
        let notice: NoticeText
        let mayBePrivate: Bool
        /// Where the hiker can be to start it. Empty when it can't be walked.
        let starts: [[Coordinate]]
        /// Nil when no time can be said.
        private let hasTime: Bool

        init(_ plan: RoutePlan, of subject: Subject) {
            self.subject = subject
            (length, climb, kindLine) = (plan.route.length, plan.climb, plan.kindLine)
            (notice, mayBePrivate) = (NoticeText(plan), !plan.mayBePrivate.isEmpty)
            starts = plan.isReady ? [plan.route.line] + plan.hike.parking.map { [$0.coordinate] } : []
            hasTime = plan.unknown.isEmpty
        }

        static func == (a: Glance, b: Glance) -> Bool { a.subject == b.subject }

        /// As `RoutePlan.lengthLine`.
        func lengthLine(for pace: PersonalPace) -> String {
            RoutePlan.lengthLine(length, hasTime ? pace.forecast(for: length, climb: climb) : nil)
        }

        /// How far away it is, m.
        func away(from place: Coordinate?) -> Double? {
            place.flatMap { place in starts.map { place.distance(to: $0) }.min() }
        }
    }

    private(set) var list = OwnList()
    /// Of the routes that were looked at.
    private var glances: [Route.ID: Glance] = [:]

    private let store: OwnListStore
    /// The last one, as whoever has just looked at a route starts it. Editions never change, so it stays right.
    @ObservationIgnored private var last: (subject: Glance.Subject, plan: RoutePlan)?
    /// The routes on the screen that nobody has looked at yet.
    @ObservationIgnored private var waiting: [Glance.Subject] = []
    /// One look at a time, so that only one region is unpacked in memory for them.
    @ObservationIgnored private var looking: Task<Void, Never>?

    @ObservationIgnored private var reading: Task<OwnWord?, Never>?

    private let notes: StepNotes?
    /// What the iPhone knows this list by.
    @ObservationIgnored private var word: OwnWord?
    /// The list is on the screen for the first time.
    @ObservationIgnored private var showing: StepNotes.Step?

    /// - Parameter notes: What has stopped the app is left aside.
    init(store: OwnListStore, notes: StepNotes? = nil) { (self.store, self.notes) = (store, notes) }

    // MARK: From the iPhone

    /// Shows what is there.
    /// - Parameter isHiking: What has come since waits until the hike is over.
    /// - Returns: What to say to the iPhone. Nil when nobody knows, such as on a locked watch: the list stays as it was.
    @discardableResult
    func read(isHiking: Bool = false) async -> OwnWord? {
        // Two at almost the same time could else end in either order, and the older list stay.
        let before = reading
        let task = Task { () -> OwnWord? in
            _ = await before?.value
            return await readNow(isHiking: isHiking)
        }
        reading = task
        return await task.value
    }

    private func readNow(isHiking: Bool) async -> OwnWord? {
        guard let held = await Self.held(in: store, takingNew: !isHiking) else { return nil }
        word = held.word
        if held.list != list {
            willBeShown()
            list = held.list
            let ids = Set(list.routes.map(\.id))
            glances = glances.filter { ids.contains($0.key) }
        }
        return held.word
    }

    @concurrent
    private static func held(in store: OwnListStore, takingNew: Bool) async -> (list: OwnList, word: OwnWord)? {
        if takingNew { store.takeNew() }
        return try? store.held()
    }

    /// Until `wasShown` the list is what stops the app, if anything does.
    func willBeShown() {
        guard let word else { return }
        showing?.end()
        showing = store.willBeShown(word)
    }

    /// - Parameter isSure: The hiker has seen it for a moment. Else the app only went to the background.
    func wasShown(isSure: Bool) async {
        showing?.end()
        showing = nil
        // The one on the screen now. A newer one can be on the disk already.
        if isSure, let word { await Self.wasShown(word, in: store) }
    }

    @concurrent
    private static func wasShown(_ word: OwnWord, in store: OwnListStore) async { store.wasShown(word) }

    // MARK: On the trails of today

    /// A route that has stopped the app isn't looked at again on the same trails. It stays in the list, and says that it can't be
    /// checked.
    nonisolated private static func thing(_ route: Route, _ edition: Int) -> StepNotes.Thing {
        var line = ShortHash()
        for place in route.line {
            for value in [place.latitude, place.longitude] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { line.add($0) }
            }
        }
        return .init(.route, "\(route.id.uuidString)-\(line.text)-\(edition)")
    }

    /// The same as `Edition.plan`, but it notes which routes it is working on.
    private func plan<Part: Sendable>(
        _ routes: [Route], in edition: Edition, _ part: @escaping @Sendable (Route, RoutePlan) -> Part
    ) async -> [Part] {
        guard let notes else { return await edition.plan(routes, part) }
        let number = edition.number
        let fine = routes.filter { !notes.isAside(Self.thing($0, number)) }
        let aside = routes.filter { !fine.contains($0) }.map { part($0, RoutePlan(unread: $0)) }
        guard !fine.isEmpty else { return aside }
        let step = notes.begin(.lookAtRoutes, fine.map { Self.thing($0, number) })
        defer { step.end() }
        return await edition.plan(fine, isAbout: { step.turn(to: $0.map { Self.thing($0, number) }) }, part) + aside
    }

    /// Nil until it was looked at with this edition: what an older one said must not stay on the screen.
    func glance(at route: Route, in edition: Edition) -> Glance? {
        glances[route.id].flatMap { $0.subject == .init(route: route, edition: edition.number) ? $0 : nil }
    }

    /// For a row of a list. All rows that wait are looked at together, as the trails around them are read once for all. Those
    /// that are off the screen by then are left out.
    func look(at route: Route, in edition: Edition) async {
        let subject = Glance.Subject(route: route, edition: edition.number)
        guard glance(at: route, in: edition) == nil else { return }
        waiting.append(subject)
        // The same route can be on the page below too, and wait there.
        defer { if let i = waiting.firstIndex(of: subject) { waiting.remove(at: i) } }
        // The other rows of the screen come right after this one.
        await Task.yield()
        while !Task.isCancelled, waiting.contains(subject) {
            if let looking {
                await looking.value
                continue
            }
            let subjects = Set(waiting.filter { $0.edition == edition.number })
            looking = Task {
                let number = edition.number
                // Only that is kept of each, as a plan has all trails around its route.
                keep(
                    await self.plan(subjects.map(\.route), in: edition) {
                        Glance($1, of: .init(route: $0, edition: number))
                    })
                waiting.removeAll { subjects.contains($0) }
                looking = nil
            }
        }
    }

    private func keep(_ new: [Glance]) {
        for glance in new where list.route(glance.subject.route.id) == glance.subject.route {
            glances[glance.subject.route.id] = glance
        }
    }

    /// The route on the trails and closures of `edition`, right now.
    func plan(_ route: Route, in edition: Edition) async -> RoutePlan {
        let subject = Glance.Subject(route: route, edition: edition.number)
        if let last, last.subject == subject { return last.plan }
        let plan = await self.plan([route], in: edition) { $1 }[0]
        // One that couldn't be read can be there the next time.
        if !plan.isUnread { last = (subject, plan) }
        keep([Glance(plan, of: subject)])
        return plan
    }
}

extension OwnListStore {
    /// Where the app keeps them. Not in a backup, as the iPhone sends them again.
    static var ofTheApp: OwnListStore {
        #if DEBUG
            if let store = ofATest { return store }
        #endif
        return OwnListStore(
            root: URL.applicationSupportDirectory.appending(path: "Own", directoryHint: .isDirectory), notes: .ofTheApp)
    }

    #if DEBUG
        /// What a UI test brings along: the folders of an iPhone app.
        private static var ofATest: OwnListStore? {
            let given = ProcessInfo.processInfo.environment
            guard let folder = given["OWN_FROM"].map({ URL(filePath: $0, directoryHint: .isDirectory) }) else {
                return nil
            }
            let store = OwnListStore(
                root: folder.appending(path: "OnWatch", directoryHint: .isDirectory), notes: .ofTheApp)
            let routes = RouteStore(root: folder.appending(path: "Routes", directoryHint: .isDirectory))
            if let list = try? OwnList(routes: routes, favorites: Favorites(folder: folder)) {
                try? store.keep(list, number: Int64(Date.now.timeIntervalSince1970 * 1000))
            }
            return store
        }
    #endif
}

extension Hike {
    /// To tell a route from the trail that it uses most, whose id its hike has.
    var startID: String { route?.id.uuidString ?? id }
}
