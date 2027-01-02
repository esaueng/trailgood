import Foundation
import Observation
import TrailKit
import UIKit

@MainActor @Observable
final class AppModel {
    enum State {
        case opening
        case ready(Edition)
        case failed(String)
    }

    private(set) var state = State.opening {
        didSet { if case .ready(let edition) = state { onEdition?(edition) } }
    }
    /// The trails in use now, for the watch.
    @ObservationIgnored var onEdition: ((Edition) -> Void)?
    private(set) var recordings: [HikeRecording] = []
    /// Every hike of the state in outline, the nearest first, from where, and from which edition. Each screen decides when
    /// to show a new order.
    struct Order {
        var hikes: [Nearby] = []
        var place: Coordinate?
        var edition = 0
    }
    private(set) var nearby = Order()
    /// Nil for a moment after the app has opened.
    private(set) var search: HikeSearch?
    /// Looking for newer trails and closures.
    enum Look: Equatable { case idle, looking, isNewest, failed(String) }
    private(set) var look = Look.idle
    /// The hike being followed.
    var session: HikeSession? {
        didSet {
            if session !== oldValue { toWatch.lookAtMaps() }
            guard let session, session !== oldValue else { return }
            sending.stop()
            hikers.stop()
            frame.beginHike()
            // As the page of the trail has it.
            let place = session.hike.start ?? session.hike.mark
            let start = Date(timeIntervalSince1970: session.recording.startedAt)
            session.findWeather = { [forecasts] in
                await forecasts.weather(at: $0, during: $1, since: start, from: place)
            }
            session.findTrails = { [weak self] place, path in
                guard let self, case .ready(let edition) = state else { return nil }
                return try? await edition.surroundings(of: place, along: path)
            }
            session.findTurns = { [weak self] course, closed in
                guard let self, case .ready(let edition) = state else { return nil }
                return try? await edition.turns(along: course, closed: closed)
            }
        }
    }
    /// A hike begins, and `session` isn't there yet.
    private var isBeginning = false { didSet { if isBeginning != oldValue { toWatch.lookAtMaps() } } }
    /// The hike that is being opened again, or for the watch.
    private var reopened: HikeRecording.ID?
    /// A hike that was never ended, from too long ago to go on without asking.
    var forgotten: HikeRecording? { didSet { if forgotten?.id != oldValue?.id { toWatch.lookAtMaps() } } }
    /// Nothing connects by itself then.
    var isOnAHike: Bool { session != nil || forgotten != nil || isBeginning }
    /// Why a hike could not start or be deleted, for an alert.
    var problem: String?

    /// A route from a file, not saved yet.
    struct Opened {
        var plan: RoutePlan
        /// Only the longest line of the file is used.
        var hasMore: Bool
    }

    /// The same hike on the watch.
    let companion: HikeCompanion
    /// A hike is over that both devices had. The file from the watch may have waited for that.
    @ObservationIgnored var onHikeOver: ((HikeRecording.ID) -> Void)?
    private let standBy = StandBy()
    /// What has waited for the end of the last hike is still being used.
    private var releasing: Task<Void, Never>?

    /// Which screen is open, and what is on the map.
    let frame = Frame()
    /// The trails and routes with a star, the last one first.
    private(set) var favorites: [Favorite] = []
    /// The saved routes, each checked against the closures of this edition. Newest first.
    private(set) var routes: [RoutePlan] = []
    /// Until then nothing may say that there are none.
    private(set) var hasReadRoutes = false
    /// How often the routes were read or changed. Only the last reading counts, as an earlier one can end after it.
    private var readings = 0
    private(set) var opened: Opened?
    /// A file that came before the trails were open.
    private var waiting: URL?
    /// Where the saved hikes went that were on screen. Gone when another recording of one comes.
    private var walked: [HikeRecording.ID: [[Coordinate]]] = [:]
    /// How much the saved hikes went up, m, as far as it is known.
    private var climbs: [HikeRecording.ID: Double] = [:]
    /// Which recording there is of each saved hike. Another one can come from the watch, also while the page of the hike is open.
    private(set) var versions: [HikeRecording.ID: HikeStore.Version] = [:]
    /// Those that were looked at with this edition, also without finding anything.
    @ObservationIgnored private var hasLookedForClimb: Set<HikeRecording.ID> = []
    @ObservationIgnored private var climbsFrom: Int?
    private var openingRoutes: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    /// Shows each edition that the library changes to.
    private var following: Task<Void, Never>?
    /// The regions whose maps show the hike being followed.
    private(set) var sessionRegions: Set<Region.ID> = []
    /// When the app last heard whether there is something newer.
    private var lookedAt = Date.distantPast
    /// The nearest region, whose hikes are read before one is opened.
    private var readAhead: Region.ID?

    /// How long the trails and closures are used without looking for newer ones, s.
    private static let lookEvery = 3600.0

    let maps: Maps
    /// The weather for all of Michigan, as it is on this iPhone.
    let forecasts: Forecasts
    private let library: Library
    /// What iOS has downloaded while the app was closed. Nil in a UI test.
    private let events: LibraryEvents?
    let whereabouts = Whereabouts()
    let store: HikeStore
    /// Copies of finished hikes in Apple Health, if the hiker wants them.
    let health: HealthHikes
    /// The heart rate of finished hikes, if the hiker wants to see it.
    let hearts = HeartRates()
    /// How fast the hiker usually is.
    let paces: Paces
    /// Hikes that go to TrailGood, to help the map.
    let sending: Sending
    /// Routes that hikers offer to each other.
    let hikers = HikerRoutes()
    /// The hiker's photos that other hikers may see.
    let sentPhotos: PhotoSending
    /// The hiker's own photos of finished hikes.
    let photos: HikePhotos
    /// Photos that other hikers took on the trails.
    let trailPhotos = TrailPhotos()
    private let routeStore: RouteStore

    private let stars = Favorites(
        folder: URL.applicationSupportDirectory.appending(path: "Later", directoryHint: .isDirectory))

    /// All that the watch gets in files.
    let toWatch: ToWatch
    /// A route or a favorite has changed.
    @ObservationIgnored var onOwnList: (() -> Void)?
    /// Whether the watch has them as they are here. Nil when it hasn't said so.
    @ObservationIgnored var hasWatchOwnList: () -> Bool? = { nil }

    #if DEBUG
        @ObservationIgnored private var test: TestLibrary?
    #endif

    init() {
        var hikes = URL.applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory)
        #if DEBUG
            hikes = TestLibrary.hikes ?? hikes
        #endif
        var routes = URL.applicationSupportDirectory.appending(path: "Routes", directoryHint: .isDirectory)
        #if DEBUG
            routes = TestLibrary.routes ?? routes
        #endif
        routeStore = RouteStore(root: routes)
        store = HikeStore(root: hikes)
        health = HealthHikes(store: store)
        paces = Paces(hikes: store)
        sending = Sending(store)
        photos = HikePhotos(store)
        sentPhotos = PhotoSending(hikers)
        favorites = stars.all
        let ownList: @Sendable () throws -> OwnList = { [routeStore, stars] in
            try OwnList(routes: routeStore, favorites: stars)
        }
        #if DEBUG
            companion = HikeCompanion(wire: OtherDevice.inTheApp ?? WatchWire())
        #else
            companion = HikeCompanion(wire: WatchWire())
        #endif
        #if DEBUG
            if let test = TestLibrary() {
                (library, events, forecasts) = (test.library, nil, Forecasts(test.weather))
                maps = Maps(library, connection: Connection(from: test.folder))
                toWatch = ToWatch(files: TestWatch.inTheApp ?? SystemFiles(), maps: library, list: ownList)
                (self.test, waiting) = (test, test.route)
                health.onSaved = { [weak self] in self?.readHikes() }
                forecasts.onChange = { [weak self] in self?.session?.lookAtWeather() }
                return
            }
        #endif
        // Right away, as iOS can start the app only to hand over what it has downloaded.
        (library, events) = Library.inApp(
            root: URL.applicationSupportDirectory.appending(path: "Trails", directoryHint: .isDirectory),
            bundle: Bundle.main.url(forResource: "Trails", withExtension: nil),
            rule: { Maps.cellularRule })
        maps = Maps(library, connection: Connection())
        toWatch = ToWatch(files: SystemFiles(), maps: library, list: ownList)
        forecasts = Forecasts(
            .inApp(
                root: URL.applicationSupportDirectory.appending(path: "Weather", directoryHint: .isDirectory)))
        health.onSaved = { [weak self] in self?.readHikes() }
        forecasts.onChange = { [weak self] in self?.session?.lookAtWeather() }
    }

    /// Opens the trails once, however often it is called, and waits until they are open.
    func open() async {
        let task = opening ?? Task { await openLibrary() }
        opening = task
        await task.value
    }

    private func openLibrary() async {
        sending.mayConnect = { [weak self] in self.map { !$0.isOnAHike } ?? false }
        hikers.mayConnect = sending.mayConnect
        toWatch.forMaps = { [weak self] in
            let isSaving = ProcessInfo.processInfo.isLowPowerModeEnabled
            return ToWatch.ForMaps(
                pause: self?.isOnAHike != false ? .hike : isSaving ? .lowPower : nil,
                here: Set(self?.maps.files.keys.map(\.self) ?? []))
        }
        let powerChanges = NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange)
            .map { _ in }
        Task { [toWatch] in for await _ in powerChanges { toWatch.lookAtMaps() } }
        #if DEBUG
            TestWatch.inTheApp?.follow(toWatch)
        #endif
        let unfinished = store.all().filter { $0.endedAt == nil }
        do {
            var edition = try await library.open(isHiking: !unfinished.isEmpty)
            // Before anything for the screens, so that no fix is lost, and before the list shows, so that a tap on another
            // hike cannot get in the way.
            await resume(unfinished, in: edition)
            await forecasts.open(isHiking: session != nil || forgotten != nil)
            if !unfinished.isEmpty, session == nil, forgotten == nil { edition = await library.hikeEnded() ?? edition }
            await takeOverOldMap()
            #if DEBUG
                await test?.putMaps()
                if let test, test.putHike(on: edition, in: store) { reload() }
                Task { if await TestLibrary.walkBack(in: store) { reload() } }
            #endif
            await maps.follow()
            nearby = Order(hikes: await Self.sorted(edition.hikes, from: nil), edition: edition.number)
            // On a hike nobody sees the lists.
            if session == nil { await SmallMaps.shared.open(scale: UITraitCollection.current.displayScale) }
            state = .ready(edition)
            companion.begin(for: self)
            #if DEBUG
                if let id = UserDefaults.standard.string(forKey: "otherTrail") {
                    OtherDevice.inTheApp?.trail = try await edition.hike(id)
                }
            #endif
            search = await Self.search(in: edition)
            openingRoutes = Task(priority: .utility) { await openRoutes() }
            Task(priority: .utility) { await hikers.open() }
            trailPhotos.follow(self)
            following = Task { for await edition in await library.editions() { await use(edition) } }
        } catch {
            // Saved hikes do not need the trails.
            reload()
            await forecasts.open(isHiking: false)
            state = .failed(error.localizedDescription)
        }
    }

    /// The version of the app that had only Northeast Michigan unpacked its map here. It is still good, so nobody has to
    /// get it again.
    private func takeOverOldMap() async {
        let root = URL.applicationSupportDirectory.appending(path: "Packs", directoryHint: .isDirectory)
        guard let packs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            return
        }
        for pack in packs where pack.pathExtension.isEmpty {
            do {
                try await library.takeOver(
                    basemap: pack.appending(path: "basemap.pmtiles"), terrain: pack.appending(path: "terrain.pmtiles"),
                    as: "northeast-michigan")
            } catch .noSpace {
                // It is tried again the next time.
                return
            } catch .inUse {
                // So is this, without a hike.
                return
            } catch {}
        }
        try? FileManager.default.removeItem(at: root)
    }

    /// For what iOS has downloaded while the app was closed.
    func takeDownloads() async {
        await open()
        // One of them can be a map for the watch, and somebody has to ask for it.
        if case .ready(let edition) = state { await toWatch.offer(edition) }
        await events?.handle()
        // Then it goes on its way there, and the next one is asked for.
        try? await Task.sleep(for: .seconds(2))
    }

    /// The watch has a map now, and can wake the app only to say this. The next one is asked for before the app sleeps again.
    func watchHasTakenMap() async {
        let app = UIApplication.shared
        let time = app.beginBackgroundTask()
        await open()
        if case .ready(let edition) = state { await toWatch.offer(edition) }
        try? await Task.sleep(for: .seconds(2))
        app.endBackgroundTask(time)
    }

    // MARK: Newer trails and closures

    /// Looks for them on opening, and again when the last time is more than an hour ago.
    func cameToFront() async {
        // Before anything that takes a while, as the app can be left meanwhile.
        sending.isInFront = true
        hikers.isInFront = true
        trailPhotos.isInFront = true
        await open()
        hasChanged()
        await library.appIsInFront(true)
        // It waits for nothing, and nothing for it.
        Task { await forecasts.look() }
        sending.run()
        // What has failed or was waited for too long.
        toWatch.lookAtMaps()
        if Date.now.timeIntervalSince(lookedAt) > Self.lookEvery { await update() }
        hikers.cameToFront()
        trailPhotos.cameToFront()
        if case .ready = state, session == nil, forgotten == nil { await maps.renew() }
    }

    /// Lets iOS go on with the maps.
    func wentAway() {
        sending.isInFront = false
        hikers.isInFront = false
        trailPhotos.isInFront = false
        let app = UIApplication.shared
        // It ends long before iOS would.
        let time = app.beginBackgroundTask()
        Task {
            await library.appIsInFront(false)
            // The pieces are asked for one after the other.
            try? await Task.sleep(for: .seconds(2))
            app.endBackgroundTask(time)
        }
    }

    /// Never during a hike.
    func update() async {
        guard case .ready = state, session == nil, forgotten == nil, look != .looking else { return }
        look = .looking
        do {
            switch try await library.update() {
            case .new(let edition): await use(edition)
            // Someone is just putting a new one there. It is asked again the next time.
            case .notNow: return look = .idle
            // The library can have got it by itself a moment ago, and it may not be on the screens yet.
            case .upToDate: if let edition = await library.edition { await use(edition) }
            // It is used once the hike has ended.
            case .waitsForHike: return (look, lookedAt) = (.idle, .now)
            }
            (look, lookedAt) = (.isNewest, .now)
        } catch {
            look = .failed(
                error == .noConnection
                    ? "There’s no connection right now. TrailGood tries again when you open it."
                    : error.localizedDescription)
        }
    }

    /// Shows a newer edition on every screen.
    private func use(_ edition: Edition) async {
        guard case .ready(let old) = state, edition.number > old.number else { return }
        let place = nearby.place
        let hikes = await Self.sorted(edition.hikes, from: place)
        let search = await Self.search(in: edition)
        // Another one can have come meanwhile.
        guard case .ready(let old) = state, edition.number > old.number else { return }
        (nearby, self.search) = (Order(hikes: hikes, place: place, edition: edition.number), search)
        state = .ready(edition)
        await loadRoutes()
    }

    @concurrent
    private static func search(in edition: Edition) async -> HikeSearch {
        HikeSearch(edition.hikes, regions: edition.regions)
    }

    /// Sorts the hikes from where the hiker is now.
    func sortHikes() async {
        guard case .ready(let edition) = state, let place = whereabouts.place, place != nearby.place else { return }
        let hikes = await Self.sorted(edition.hikes, from: place)
        // Only the last place counts, and only the newest edition.
        guard !Task.isCancelled, nearby.edition == edition.number else { return }
        nearby = Order(hikes: hikes, place: place, edition: edition.number)
        guard session == nil, let region = hikes.first?.hike.region, region != readAhead else { return }
        readAhead = region
        Task(priority: .utility) { _ = try? await edition.hikes(in: region) }
    }

    /// Goes over every point of every trail, so off the main thread.
    @concurrent
    private static func sorted(_ hikes: [Hike], from place: Coordinate?) async -> [Nearby] { hikes.sorted(from: place) }

    // MARK: Hikes

    /// - Parameter hike: As the hiker has seen it.
    func start(_ hike: Hike) async {
        // One from the watch can be coming right now. That is shown in a moment.
        guard session == nil, !isBeginning, case .ready(let edition) = state else { return }
        isBeginning = true
        sending.stop()
        hikers.stop()
        await releasing?.value
        // From here on nothing changes under the hike.
        await library.hikeBegan(in: Set(edition.regions.map(\.id)))
        await forecasts.hikeBegan()
        await begin(hike)
        isBeginning = false
        guard let session else {
            let releasing = Task { await release() }
            self.releasing = releasing
            return await releasing.value
        }
        companion.began(session)
        await library.hikeBegan(in: sessionRegions)
    }

    private func begin(_ hike: Hike) async {
        guard let edition = await library.edition else { return }
        await use(edition)
        do {
            // Once more against the closures, right before anyone is led along it.
            var (now, regions): (Hike, Set<Region.ID>)
            if hike.hasNoTrail {
                (now, regions) = (hike, self.regions(near: whereabouts.place))
            } else if let route = hike.route {
                guard let plan = await plan(route), plan.isReady else {
                    problem = "This route can’t be walked now. Open it in Plan to see why."
                    return
                }
                (now, regions) = (plan.hike, plan.regions)
            } else {
                guard let full = try await edition.hike(hike.id) else {
                    problem = "This trail isn’t in our data any more."
                    return
                }
                (now, regions) = (full, Set([full.region].compactMap(\.self)))
                guard full.hasSameClosures(as: hike), full.access.status != .closed else {
                    problem = "The closures on this trail have just changed. Look at them before you start."
                    return
                }
            }
            let isThere = whereabouts.isTooFar(from: now) == false
            let new = try await HikeSession.start(
                now, from: edition, isThere: isThere, pace: paces.pace, store: store)
            (session, sessionRegions) = (new, regions)
        } catch is CancellationError {
            // The hiker has gone back.
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
    }

    /// Whose maps show what is around a place. All of them while nobody knows where that is.
    func regions(near place: Coordinate?) -> Set<Region.ID> {
        guard case .ready(let edition) = state else { return [] }
        guard let place else { return Set(edition.regions.map(\.id)) }
        return Set([Self.region(near: place, in: edition)].compactMap(\.self))
    }

    private nonisolated static func region(near place: Coordinate?, in edition: Edition) -> Region.ID? {
        place.flatMap { edition.nearestTrail(to: $0, within: 50_000) }.flatMap { edition.outline($0.hike)?.region }
    }

    func goOn(with recording: HikeRecording) async {
        // It is open all along, as the watch had recorded it.
        if session?.id == recording.id { return companion.goOnAlone() }
        guard session == nil, !isBeginning, case .ready(let edition) = state else { return }
        (isBeginning, reopened) = (true, recording.id)
        defer { (isBeginning, reopened) = (false, nil) }
        sending.stop()
        hikers.stop()
        await releasing?.value
        guard let hike = await hike(of: recording, in: edition) else { return }
        do {
            session = try await HikeSession.resume(recording, hike: hike.hike, store: store)
            sessionRegions = hike.regions
            if let session { companion.began(session) }
            await library.hikeBegan(in: hike.regions)
            await forecasts.hikeBegan()
        } catch {
            problem = "Couldn’t go on with your hike. \(error.localizedDescription)"
        }
    }

    /// What has waited for the end of the hike is used now.
    private func release() async {
        sessionRegions = []
        await forecasts.hikeEnded()
        if let edition = await library.hikeEnded() { await use(edition) }
        sending.run()
        hikers.run()
    }

    /// Ends and saves a hike that does not go on.
    func finish(_ recording: HikeRecording) {
        if let session, session.id == recording.id {
            if session.endWhereLastHeard() { showSaved(session) }
            return
        }
        save(recording)
        reload()
        Task { await release() }
    }

    /// False when it could not be saved.
    @discardableResult
    private func save(_ recording: HikeRecording) -> Bool {
        do {
            try store.close(recording)
            placePhotos(of: recording)
            // The file from the watch can have waited for that.
            onHikeOver?(recording.id)
            return true
        } catch {
            problem = "Couldn’t save \(recording.yourHike). \(error.localizedDescription)"
            return false
        }
    }

    /// A hike that was over can have gone on, and it has its photos from before.
    private func placePhotos(of recording: HikeRecording) {
        Task { await photos.recordingHasChanged(recording.id) }
    }

    /// Ends the hike without keeping it.
    func discard(_ session: HikeSession) {
        if session.asksOther { return companion.ask(for: .drop) }
        delete(session)
        companion.dropped(session.id)
    }

    private func delete(_ session: HikeSession) {
        do {
            try session.discard()
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
        }
        close(saved: nil)
    }

    /// Ends and saves the hike, and opens its page. When it can't be saved the hike stays, and its screen says why.
    func end(_ session: HikeSession) {
        if session.asksOther { return companion.ask(for: .end) }
        if session.end() { showSaved(session) }
    }

    private func showSaved(_ session: HikeSession) {
        // The one of the watch has the heart rate. Its file says which it is, or that there is none.
        if companion.otherHasWorkout(of: session.id) {
            store.expectWorkout(of: session.id, until: Date.now.timeIntervalSince1970 + 86_400)
        }
        let recording = store.saved(session.id) ?? session.recording
        // What is on the map already stays there. A drive home isn't part of the hike, so with one it is read again.
        if session.tracker.end(at: recording.endedAt ?? .infinity).distance == session.tracker.distance {
            walked[recording.id] = session.tracker.path.filter { $0.count >= 2 }
        }
        close(saved: recording)
    }

    private func close(saved: HikeRecording?) {
        frame.endHike(saved)
        if let saved { placePhotos(of: saved) }
        if let id = session?.id { onHikeOver?(id) }
        if session?.id == forgotten?.id { forgotten = nil }
        session = nil
        standBy.update(isNeeded: false)
        standBy.heard(isNeeded: false)
        reload()
        let releasing = Task { await release() }
        self.releasing = releasing
        Task {
            await releasing.value
            if UIApplication.shared.applicationState != .background { await cameToFront() }
        }
    }

    func delete(_ recording: HikeRecording, alsoFromHealth: Bool = false) {
        do {
            try sending.stopSending { $0 == recording.id }
            try sentPhotos.forget { $0 == recording.id }
            try store.delete(recording, alsoFromHealth: alsoFromHealth)
            walked[recording.id] = nil
            SmallMaps.shared.forget(recording.id)
            sending.forget(recording.id)
            photos.forget(recording.id)
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
            // Some of it can be gone.
            placePhotos(of: recording)
        }
        reload()
    }

    /// False when it is still there: once it is deleted here, nobody could try again to remove it from Apple Health. One that
    /// the watch saved there is deleted here all the same, as trying again may never help.
    func deleteAlsoFromHealth(_ recording: HikeRecording) async -> Bool {
        do {
            return try await sending.deleting({ $0 == recording.id }) { await removeFromHealthAndDelete(recording) }
        } catch {
            problem = "Couldn’t delete the hike. \(error.localizedDescription)"
            return false
        }
    }

    private func removeFromHealthAndDelete(_ recording: HikeRecording) async -> Bool {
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

    /// Deletes every saved hike, and what the pace learned from them goes too. One that is under way stays, and so do the routes.
    /// What came of it is in `DeletedHikes.text`.
    ///
    /// - Parameter alsoFromHealth: Offer it only when one of `recordings` has a `healthWorkout`.
    func deleteAllHikes(alsoFromHealth: Bool = false) async -> DeletedHikes {
        let underWay = Set([session?.recording.id, forgotten?.id].compactMap(\.self))
        // First what others have of them, as nobody could take that back later.
        do { try sentPhotos.forget { !underWay.contains($0) } } catch { return store.noneDeleted(except: underWay) }
        let deleted =
            (try? await sending.deleting({ !underWay.contains($0) }) {
                await health.deleteAll(alsoFromHealth: alsoFromHealth, except: underWay)
            }) ?? store.noneDeleted(except: underWay)
        for id in deleted.gone {
            (walked[id], climbs[id]) = (nil, nil)
            SmallMaps.shared.forget(id)
            sending.forget(id)
            photos.forget(id)
        }
        for id in deleted.left { await photos.recordingHasChanged(id) }
        try? FileManager.default.removeItem(at: Self.exports)
        reload()
        return deleted
    }

    /// Makes a GPX file of every saved hike, to share or save all of them at once. The files stay until the next time, or until
    /// the app starts again. What is in them is in `HikeStore.Export.text`. It takes a moment: each recording is read.
    func exportHikes() async throws -> HikeStore.Export { try await Self.export(from: store) }

    private nonisolated static let exports = URL.temporaryDirectory.appending(
        path: "Hikes", directoryHint: .isDirectory)

    @concurrent
    private static func export(from store: HikeStore) async throws -> HikeStore.Export {
        try? FileManager.default.removeItem(at: exports)
        // A folder of its own, so that two at once don't write into the same.
        return try store.export(to: exports.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    /// Where the hiker went, for a map. Empty when nothing usable was recorded.
    func lines(of recording: HikeRecording) async -> [[Coordinate]] {
        if let lines = walked[recording.id] { return lines }
        let version = versions[recording.id]
        guard let lines = try? await Self.readLines(of: recording, in: store) else { return [] }
        // Not of one that was deleted meanwhile, or that has another recording by now.
        if version == versions[recording.id], recordings.contains(where: { $0.id == recording.id }) {
            walked[recording.id] = lines
        }
        return lines
    }

    /// The same when it was read before, so that a map can have it from its first frame.
    func knownLines(of recording: HikeRecording) -> [[Coordinate]]? { walked[recording.id] }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func readLines(of recording: HikeRecording, in store: HikeStore) async throws -> [[Coordinate]] {
        try store.lines(of: recording)
    }

    /// Mile by mile and up and down, for the page after a hike and that of a saved one. Nil when it can't be read. Ask again when
    /// `Units.isMetric` changes: the parts are miles or kilometers.
    func review(of recording: HikeRecording) async -> HikeReview? {
        let heights = await heights(for: recording)
        return try? await Self.review(of: recording, over: heights, every: Units.longUnit, in: store)
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func review(
        of recording: HikeRecording, over heights: TrailHeights?, every unit: Double, in store: HikeStore
    ) async throws -> HikeReview {
        try store.review(of: recording, over: heights, every: unit)
    }

    /// Those of the trails it was on, as the newest data has them.
    private func heights(for recording: HikeRecording) async -> TrailHeights? {
        guard case .ready(let edition) = state else { return nil }
        return await hike(of: recording, in: edition)?.hike.heights
    }

    /// The saved hikes of each year together, the newest first. A year has a climb once `countClimbs` has found it for all of its
    /// hikes, and never when one isn't known.
    var years: [HikeYear] { HikeYear.all(recordings, climbs: climbs) }

    /// Looks up how much each saved hike climbed, one after the other. Call it when the page with the years shows. The first time
    /// it reads every recording, and after that only new ones.
    func countClimbs() async {
        guard case .ready(let edition) = state else { return }
        if climbsFrom != edition.number { (climbsFrom, hasLookedForClimb) = (edition.number, []) }
        for recording in recordings where climbs[recording.id] == nil && !hasLookedForClimb.contains(recording.id) {
            let version = versions[recording.id]
            let heights = await heights(for: recording)
            let climb = try? await Self.climb(of: recording, over: heights, in: store)
            // The page is gone, or a newer edition has come.
            guard !Task.isCancelled, climbsFrom == edition.number else { return }
            guard version == versions[recording.id] else { continue }
            hasLookedForClimb.insert(recording.id)
            if let climb { climbs[recording.id] = climb.up }
        }
    }

    @concurrent
    private static func climb(
        of recording: HikeRecording, over heights: TrailHeights?, in store: HikeStore
    ) async throws -> HikeReview.Climbed? {
        try store.climb(of: recording, over: heights)
    }

    /// Also when a hike has come from the watch.
    func reload() {
        readHikes()
        paces.update()
        health.saveWaiting()
    }

    private func readHikes() {
        recordings = store.all().filter { $0.endedAt != nil }
        for recording in recordings {
            let version = store.version(of: recording)
            guard let old = versions.updateValue(version, forKey: recording.id), old != version else { continue }
            // All that was read of the old one.
            (walked[recording.id], climbs[recording.id]) = (nil, nil)
            hasLookedForClimb.remove(recording.id)
            SmallMaps.shared.renew(recording.id)
            placePhotos(of: recording)
        }
    }

    // MARK: Routes

    /// The hike a recording is on, and the regions whose maps show it. With a route it is the trails around that, and
    /// without the route when a newer edition has something closed on it.
    private func hike(of recording: HikeRecording, in edition: Edition) async -> (hike: Hike, regions: Set<Region.ID>)?
    {
        // As it was when it began, wherever that was. Only of one that isn't over.
        if recording.endedAt == nil, let hike = await Self.handed(recording, in: store) {
            return (hike, regions(of: hike, in: edition))
        }
        // On others it would be led and warned wrongly.
        if recording.endedAt == nil, !recording.began(on: edition) { return nil }
        if recording.hasNoTrail {
            return (.withoutTrail(named: recording.hikeName), Set(edition.regions.map(\.id)))
        }
        if let route = recording.route {
            let plan = await Self.plan(route, in: edition)
            if plan.isReady || !plan.along.isEmpty { return (plan.hike, plan.regions) }
        }
        return (try? await edition.hike(recording.hikeID)).map { ($0, Set([$0.region].compactMap(\.self))) }
    }

    @concurrent
    private static func handed(_ recording: HikeRecording, in store: HikeStore) async -> Hike? {
        (try? store.paper(of: recording.id)?.value(HandedHike.self))?.hike
    }

    private func regions(of hike: Hike, in edition: Edition) -> Set<Region.ID> {
        if hike.hasNoTrail { return Set(edition.regions.map(\.id)) }
        let region = hike.region ?? Self.region(near: hike.start ?? hike.lines.first?.first, in: edition)
        return Set([region].compactMap(\.self))
    }

    /// For a screen that shows the routes. Whoever waits lends the work their priority, so that it isn't done in the
    /// background any more.
    func hurryRoutes() async { await openingRoutes?.value }

    private func openRoutes() async {
        // A trail is there already, so its link doesn't wait for the routes.
        if let link = waiting, TrailLink.trail(link) != nil { await openWaiting() }
        // What was shared last time has been read by now.
        try? FileManager.default.removeItem(at: SharedFile.folder)
        try? FileManager.default.removeItem(at: Self.exports)
        await photos.tidy()
        #if DEBUG
            // A UI test looks at the screens until then.
            try? await Task.sleep(for: .seconds(UserDefaults.standard.double(forKey: "routesWait")))
        #endif
        await loadRoutes()
        await openWaiting()
    }

    private func openWaiting() async {
        guard let url = waiting else { return }
        waiting = nil
        await open(url)
    }

    private func loadRoutes() async {
        guard case .ready(let edition) = state else { return }
        readings += 1
        let reading = readings
        var plans: [RoutePlan] = []
        for route in routeStore.all() { plans.append(await Self.plan(route, in: edition)) }
        guard reading == readings else { return }
        (routes, hasReadRoutes) = (plans, true)
    }

    func plan(_ route: Route) async -> RoutePlan? {
        guard case .ready(let edition) = state else { return nil }
        return await Self.plan(route, in: edition)
    }

    /// Only with the trails along the route: joining those of the whole state would take many seconds.
    @concurrent
    private static func plan(_ route: Route, in edition: Edition) async -> RoutePlan {
        placed(await edition.plan(route), in: edition)
    }

    private nonisolated static func placed(_ plan: RoutePlan, in edition: Edition) -> RoutePlan {
        var plan = plan
        if plan.along.isEmpty { plan.region = region(near: plan.route.line.first, in: edition) }
        return plan
    }

    /// To build a route on the trails around a hike, or to change one there. Nil when they can't be read.
    func builder(around hike: Hike, changing route: Route?) async -> RouteBuilder? {
        guard case .ready(let edition) = state else { return nil }
        return await Self.builder(around: hike, changing: route, in: edition)
    }

    @concurrent
    private static func builder(around hike: Hike, changing route: Route?, in edition: Edition) async -> RouteBuilder? {
        guard let network = try? await edition.network(around: hike) else { return nil }
        guard let route else { return RouteBuilder(network: network) }
        // Planned again, as a plan only fits the trails it was made on.
        return RouteBuilder(network: network, changing: network.plan(route))
    }

    /// The same around a place on the map.
    func builder(around place: Coordinate) async -> RouteBuilder? {
        guard case .ready(let edition) = state else { return nil }
        return (try? await edition.network(around: place)).map { RouteBuilder(network: $0) }
    }

    /// Opens the map to draw a route on, a new one or `plan` to change it.
    func draw(changing plan: RoutePlan? = nil, isSaved: Bool = false) {
        let drawing = RouteDrawing(self, changing: plan, isSaved: isSaved)
        // Before the sheet goes down, which would take the map along.
        if plan == nil { frame.map.show(frame.map.scene, .here) }
        // With VoiceOver the list is what opens first.
        frame.open(.draw(drawing), at: UIAccessibility.isVoiceOverRunning ? nil : .low)
        // Where the hiker is, unless they have looked for another place.
        guard plan == nil, frame.map.isUntouched, let place = whereabouts.place, case .ready(let edition) = state,
            let trail = edition.nearestTrail(to: place, within: 50_000)
        else { return }
        frame.map.goClose(to: trail.coordinate)
    }

    /// Saves a new route, or a changed one in place of the old. False when that fails.
    func save(_ route: Route) async -> Bool {
        do {
            try routeStore.save(route)
        } catch {
            problem = "Couldn’t save the route. \(error.localizedDescription)"
            return false
        }
        onOwnList?()
        await loadRoutes()
        return true
    }

    func delete(_ route: Route) {
        do {
            try hikers.forget(route.id) { try routeStore.delete(route) }
            frame.show(.plan, [])
            routes.removeAll { $0.id == route.id }
            if favorites.contains(.route(route.id)) { star(.route(route.id), false) }
            onOwnList?()
            readings += 1
            Task { await loadRoutes() }
        } catch {
            problem = "Couldn’t delete the route. \(error.localizedDescription)"
        }
    }

    /// As it was saved, before it was fitted to today's trails.
    func savedRoute(_ id: Route.ID) -> Route? { routeStore.all().first { $0.id == id } }

    /// Opens a saved route in Plan.
    func show(_ route: Route.ID) {
        frame.show(.plan, [.route(route)])
        opened = nil
    }

    // MARK: Favorites

    func star(_ favorite: Favorite, _ hasStar: Bool) {
        do {
            if hasStar { try stars.add(favorite) } else { try stars.remove(favorite) }
        } catch {
            problem = "Couldn’t change your favorites. \(error.localizedDescription)"
        }
        favorites = stars.all
        onOwnList?()
    }

    /// - Parameter id: The route that gets it, whose name now isn't in the way.
    func suggestedName(for line: [Coordinate], on hike: Hike?, besides id: Route.ID? = nil) -> String {
        Route.suggestedName(for: line, on: hike?.name, not: routes.filter { $0.id != id }.map(\.route.name))
    }

    /// A route made of a finished hike, with a name to begin with. It is only saved when the hiker says so.
    struct Walked: Identifiable {
        var plan: RoutePlan
        /// How much of the hike isn't in it, m, as GPS was missing in between.
        var left: Double
        var id: Route.ID { plan.id }
    }

    /// Nil when there is too little of it, or when it can't be read.
    func route(of recording: HikeRecording) async -> Walked? {
        guard case .ready(let edition) = state else { return nil }
        guard var walked = try? await Self.route(of: recording, from: store, in: edition) else { return nil }
        let (plan, taken) = (walked.plan, routes.map(\.route.name))
        // What most of it is on names it, and else what the hike was called.
        let isOnTrails = plan.ownLength <= plan.route.length / 2
        walked.plan.name(
            recording.route.map { Route.numbered($0.name, not: taken) }
                ?? Route.suggestedName(
                    for: plan.route.line, on: (isOnTrails ? plan.along.first?.name : nil) ?? recording.hikeName,
                    not: taken))
        return walked
    }

    @concurrent
    private static func route(
        of recording: HikeRecording, from store: HikeStore, in edition: Edition
    ) async throws -> Walked? {
        let walks = try store.walks(of: recording)
        let network = try await edition.network(along: walks.joined().flatMap(\.line))
        guard let walked = network.line(walked: walks) else { return nil }
        let route = Route(
            name: "", savedAt: Date.now.timeIntervalSince1970, line: walked.line, walkedOn: recording.id)
        return Walked(plan: placed(network.plan(route), in: edition), left: walked.left)
    }

    /// The route that was made of a hike.
    func plan(madeOf recording: HikeRecording) -> RoutePlan? { routes.first { $0.route.walkedOn == recording.id } }

    /// Opens what a friend has sent: a link to a trail, or a file with a route. That is only saved when the hiker says so.
    func open(_ url: URL) async {
        guard case .ready(let edition) = state else {
            waiting = url
            return
        }
        let arrival = Arrival(url) { edition.outline($0) != nil }
        if arrival == .unknownTrail {
            problem =
                "TrailGood doesn’t know this trail. The link may not be complete, or the trail isn’t in our data any more."
        }
        guard arrival.opensAPage else { return }
        // Nothing drawn is lost by a file or a link from somewhere else.
        if let drawing = frame.drawing, drawing.hasSomethingToLose {
            return drawing.leave { [weak self] in
                self?.frame.close()
                Task { await self?.open(url) }
            }
        }
        if case .trail(let trail) = arrival { return frame.show(.find, [.hike(trail)]) }
        do {
            let file = try await Self.read(url)
            guard
                var plan = await plan(Route(name: file.name, savedAt: Date.now.timeIntervalSince1970, line: file.line))
            else { return }
            if plan.route.name.isEmpty { plan.name(suggestedName(for: plan.route.line, on: plan.along.first)) }
            opened = Opened(plan: plan, hasMore: file.hasMore)
            frame.show(.plan, [.opened])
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

    /// Goes on with a hike the app was following when it was closed or the phone ran out of power. After more
    /// than a short while the hiker may be at home, so the app asks first. One that can’t go on is kept in Hikes, such as
    /// one from before an update of the app whose trails are gone: on others it would be led and warned wrongly.
    private func resume(_ unfinished: [HikeRecording], in edition: Edition) async {
        for unfinished in unfinished {
            guard let (hike, regions) = await hike(of: unfinished, in: edition) else {
                if save(unfinished), !unfinished.began(on: edition) { problem = unfinished.endedOnOtherTrails }
                continue
            }
            if session == nil, forgotten == nil {
                // One that the watch records can go on there all along.
                if unfinished.writer != .watch, (try? await Self.isRecent(unfinished, in: store)) != true {
                    forgotten = unfinished
                    continue
                }
                session = try? await HikeSession.resume(unfinished, hike: hike, store: store)
                if session != nil {
                    sessionRegions = regions
                    await library.hikeBegan(in: regions)
                    continue
                }
            }
            save(unfinished)
        }
        reload()
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func isRecent(_ recording: HikeRecording, in store: HikeStore) async throws -> Bool {
        try store.isRecent(recording, at: Date.now.timeIntervalSince1970)
    }
}

// MARK: On the iPhone and the watch

extension AppModel: HikeHost {
    var trails: Edition? { if case .ready(let edition) = state { edition } else { nil } }

    var mayLocate: Bool { standBy.isOn || UIApplication.shared.applicationState == .active }

    /// The watch can wake the app only to say this.
    func hear(_ word: Data) async {
        let app = UIApplication.shared
        let time = app.beginBackgroundTask()
        await open()
        await companion.hear(word)
        app.endBackgroundTask(time)
    }

    /// The file of a hike that has ended on the watch, but isn't over here. When it isn't open either, such as one whose end this
    /// iPhone had no room for, the file finishes it. The one that the hiker is asked about waits for the answer.
    func hear(_ parcel: HikeParcel) async {
        await open()
        let hike = parcel.recording.id
        if await companion.hear(parcel) || reopened == hike || forgotten?.id == hike { return }
        onHikeOver?(hike)
    }

    func follow(_ copy: HikeCopy, on handed: HandedHike) async throws {
        await releasing?.value
        // One that begins here meanwhile goes first, and then the two find out about each other.
        guard session == nil, !isBeginning, case .ready(let edition) = state else { throw CancellationError() }
        // It is a hike like any other from here on, so nothing connects.
        (isBeginning, reopened) = (true, copy.recording.id)
        defer { (isBeginning, reopened) = (false, nil) }
        sending.stop()
        hikers.stop()
        if forgotten?.id == copy.recording.id { forgotten = nil }
        let regions = regions(of: handed.hike, in: edition)
        await library.hikeBegan(in: regions)
        await forecasts.hikeBegan()
        do {
            let new = try await HikeSession.follow(copy, on: handed, store: store)
            guard session == nil else { throw CancellationError() }
            (session, sessionRegions) = (new, regions)
        } catch {
            isBeginning = false
            if session == nil {
                let releasing = Task { await release() }
                self.releasing = releasing
                await releasing.value
            }
            throw error
        }
        // One that was over here goes on.
        readHikes()
        standBy.update(isNeeded: true)
    }

    /// The hiker has said that iOS may ask, for a hike that is here already.
    func allowToFollow() async {
        if !Whereabouts.isAllowed { await whereabouts.lookBriefly(asking: true) }
        await Announcer.ask()
        hasChanged()
    }

    func perform(_ kind: HikeWord.Order.Kind) {
        guard let session else { return }
        switch kind {
        case .pause: session.pause()
        case .goOn: session.goOn()
        case .end: end(session)
        case .drop: discard(session)
        }
        hasChanged()
    }

    func end(at end: HikeTracker.End, fixes: Int, isGuess: Bool) {
        if let session, session.end(at: end, fixes: fixes, isGuess: isGuess) { showSaved(session) }
    }

    func hasEnded() { if let session { showSaved(session) } }

    func leave(isDeleted: Bool) {
        guard let session else { return }
        if isDeleted { return delete(session) }
        // What there is of it is kept. The rest comes with the file from the watch.
        if !session.end(isGuess: true) { problem = session.saveProblem }
        close(saved: session.recording)
    }

    func hasChanged() {
        standBy.update(isNeeded: session?.isFollowing ?? false && session?.recording.isPaused == false)
    }

    func askIfStillHiking() { forgotten = session?.recording }

    func say(_ text: String) { problem = text }

    func announce(_ warning: Warning, given: @escaping @MainActor () -> Void) {
        Announcer.announce(warning, given: given)
    }

    func heard(from hike: HikeSession?) {
        standBy.heard(isNeeded: hike.map { $0.isFollowing && !$0.isEnded && !$0.recording.isPaused } ?? false)
    }
}
