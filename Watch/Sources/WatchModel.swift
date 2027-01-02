import CoreLocation
import Foundation
import OSLog
import Observation
import TrailKit
import UserNotifications
import WatchKit

import struct WaterKit.GPSFix

@MainActor @Observable
final class WatchModel {
    enum State {
        case opening
        case ready(Edition)
        case failed(String)
    }

    /// What has to be asked or said before a hike starts.
    enum Ask: Identifiable {
        /// With what there is to know of it: for a route that isn't what its hike alone says.
        case warned(Hike, NoticeText)
        /// The same for a hike that nobody has looked at, as the Action button has picked it.
        case unseen(Hike, NoticeText, [Doubt])
        case tooFar(Hike), permission(Hike)
        /// It was started on the iPhone, and nobody has said yet what this watch may.
        case permissionToFollow(Hike)

        var hike: Hike {
            switch self {
            case .tooFar(let hike), .warned(let hike, _), .unseen(let hike, _, _), .permission(let hike),
                .permissionToFollow(let hike):
                hike
            }
        }
        var id: String {
            switch self {
            case .tooFar: "far"
            case .warned: "warned"
            case .unseen: "unseen"
            case .permission: "permission"
            case .permissionToFollow: "follow"
            }
        }
    }

    private(set) var state = State.opening
    /// The trails of the full map, once it was opened.
    @ObservationIgnored let mapTrails: MapTrailsKeeper
    /// The maps from close up.
    private let shelf: MapShelf
    /// Looks at those that have come.
    @ObservationIgnored private var takingMaps: Task<Void, Never>?
    /// Something has come or was decided since that began.
    @ObservationIgnored private var hasMoreMaps = false
    /// Every trail of the state in outline, the nearest first, from where, and from which edition. Empty until the watch
    /// knows where the hiker is: the list then begins with the regions.
    struct Order {
        var hikes: [Nearby] = []
        var place: Coordinate?
        var edition = 0
    }
    private(set) var nearby = Order()
    /// The same for the start of a screen that follows it from there by itself. What makes that screen isn't made again for each place.
    var nearbyAtFirst: Order { _nearby }
    /// The way to a trail by region and park or county.
    private(set) var places: [Region.ID: [TrailPlace]] = [:]
    /// Which edition those are from.
    private(set) var placesEdition = 0
    /// The hike being followed, or the one that has just been saved.
    private(set) var session: HikeSession? {
        didSet {
            guard let session, session !== oldValue else { return }
            // Each time anew, also when the app was closed before anyone saw it.
            // The hike comes first. What was to be asked before the list waits until the app is opened the next time.
            firstStep = nil
            if session.recording.hasLostTrail == true { problem = session.recording.goesOnWithoutTrail }
            // What was new on the list isn't on the screen any more.
            if !isSettled { settle() }
            session.findTrails = { [weak self] place, path in
                guard let self, case .ready(let edition) = state else { return nil }
                // Less than on the phone, as the watch works slower and shows less at once.
                return try? await edition.surroundings(of: place, within: 3000, along: path)
            }
            session.findTurns = { [weak self] course, closed in
                guard let self, case .ready(let edition) = state else { return nil }
                return try? await edition.turns(along: course, closed: closed)
            }
        }
    }
    /// A hike that was never ended, from too long ago to go on without asking.
    var forgotten: HikeRecording?
    /// Why something could not be done, for an alert.
    var problem: String?
    var ask: Ask?
    /// One of them is in front of everything else.
    var isAsking: Bool { forgotten != nil || problem != nil || ask != nil }
    /// The `startID` of the hike that is about to start, while the watch looks where the hiker is.
    private(set) var starting: String?
    /// Without a workout only notifications can warn with the screen off.
    private var mayNotify = true
    private var steps: Task<Void, Never>?

    private static let log = Logger(subsystem: "app.trailgood", category: "hike")

    /// Newer trails and closures have come from the iPhone, and stopped the app.
    private(set) var hasLeftNewerAside = false
    /// What the list of trails really shows. Something new can wait there until nothing moves under the finger.
    struct Shown: Equatable {
        /// Nil while some of its trails wait.
        var edition: Int?
        var own: OwnWord?
    }
    /// Notes about work that is over and whose outcome was not on the screen for a moment yet. Only `willBeSeen` adds to them.
    @ObservationIgnored private var unseen: [(step: StepNotes.Step, where: Screen)] = []
    private enum Screen { case list, hike }
    /// Nil while no list is on the screen.
    @ObservationIgnored private var shown: Shown?
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// How long something new is watched on the screen. Tests don't wait that long.
    @ObservationIgnored var moment = Duration.seconds(2)
    /// The hiker has seen what there is now.
    @ObservationIgnored private var isSettled = false
    @ObservationIgnored private var isInFront = false
    /// The edition whose trails were sorted since the app was opened.
    @ObservationIgnored private var sorted: Int?
    @ObservationIgnored private var hasHeard = false
    /// Tests have one that takes long.
    @ObservationIgnored var sort: @Sendable ([Hike], Coordinate?) async -> [Nearby] = {
        await WatchModel.sorted($0, from: $1)
    }
    private var notes: StepNotes? { library.notes }

    let whereabouts = Whereabouts()
    let sender: HikeSender
    /// The hiker's routes and favorites.
    let own: OwnTrails
    /// The same hike on the iPhone.
    let companion: HikeCompanion
    let store: HikeStore
    private let source: @MainActor () -> any PlaceSource
    /// What has waited for the end of the last hike is still being used.
    private var releasing: Task<Void, Never>?
    /// A hike is being opened, by the hiker or from the iPhone. Never two at the same time.
    private(set) var isBeginning = false
    /// It is one that the Action button has picked.
    private var isBeginningByButton = false
    private let library: Library
    private let workout: WristWorkout
    /// Health is looking for a workout that went on when the app stopped.
    private var recovering: Task<Double?, Never>?

    init(
        root: URL = .applicationSupportDirectory.appending(path: "Hikes", directoryHint: .isDirectory),
        library: Library = .ofTheApp, own ownStore: OwnListStore = .ofTheApp, maps: MapShelf = .ofTheApp,
        link: any PhoneLink = SystemLink(),
        wire: (any HikeWire)? = nil, workout: WristWorkout = .shared,
        places: @escaping @MainActor () -> any PlaceSource = { SystemPlaces() },
        now: @escaping () -> Double = { Date.now.timeIntervalSince1970 }
    ) {
        (source, self.workout) = (places, workout)
        #if DEBUG
            companion = HikeCompanion(wire: wire ?? OtherDevice.inTheApp ?? PhoneWire(), now: now)
        #else
            companion = HikeCompanion(wire: wire ?? PhoneWire(), now: now)
        #endif
        (store, self.library, shelf) = (HikeStore(root: root), library, maps)
        mapTrails = MapTrailsKeeper(MapsOnWatch(maps))
        own = OwnTrails(store: ownStore, notes: library.notes)
        sender = HikeSender(store: store, trails: library, own: ownStore, maps: maps, link: link)
        sender.onTrails = { [weak self] in Task { await self?.takeTrails() } }
        sender.onWord = { [weak self] word in
            let contact = self?.companion.contact
            await self?.open()
            await self?.hear(word, arrived: contact)
        }
        // The iPhone shows it in Settings. During a hike the watch says nothing, and then this waits until after it.
        HikeScreen.choice.onChange { [weak self] _ in Task { @MainActor in await self?.sayScreen() } }
        sender.onReach = { [weak self] in self?.companion.reachabilityChanged() }
        // The app can have been cut off while it saved the workout of one of these. Before anything else, as watchOS can
        // wake the app only to send them.
        for hike in store.all() where hike.healthWorkout == nil { sender.hold(hike.id) }
    }

    // MARK: The first opening

    /// What comes before the list of trails, one after the other. Each until the hiker has answered it, so one who leaves the app on
    /// it sees it again the next time the app opens.
    enum FirstStep {
        /// Which hike screen.
        case screen
        /// Why the app wants to know where they are, before watchOS asks.
        case place
    }
    private(set) var firstStep: FirstStep?
    /// The hiker has said once whether they want the nearest trails. The list has that too.
    private static let hasAskedPlace = "hasAskedPlace"

    /// Only when the app opens with the list, and nothing lies over that.
    private func beginFirstSteps() {
        guard session == nil, !isAsking else { return }
        firstStep = HikeScreen.choice.isChosen ? stepToPlace : .screen
        #if DEBUG
            // For tests of what comes after it.
            if UserDefaults.standard.bool(forKey: "withoutFirstSteps") { firstStep = nil }
            // During a hike watchOS opens the app again without what the test gave it, so that is kept.
            let given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            if let warnings = given["warnings"] { UserDefaults.standard.set(warnings, forKey: "warnings") }
        #endif
    }

    /// Not where watchOS has asked already, whatever the answer was: the list says what is missing then.
    private var stepToPlace: FirstStep? {
        CLLocationManager().authorizationStatus == .notDetermined
            && !UserDefaults.standard.bool(forKey: Self.hasAskedPlace) ? .place : nil
    }

    #if DEBUG
        static func forgetFirstSteps() {
            for key in ["hikeScreen", hasAskedPlace] { UserDefaults.standard.removeObject(forKey: key) }
        }
    #endif

    func hasPickedScreen() { if firstStep == .screen { firstStep = stepToPlace } }

    /// - Parameter wantsNearest: Then watchOS asks, and the list is behind that already.
    func hasAnswered(wantsNearest: Bool) {
        UserDefaults.standard.set(true, forKey: Self.hasAskedPlace)
        if firstStep == .place { firstStep = nil }
        if wantsNearest { Task { await whereabouts.look(asking: true) } }
    }

    // MARK: Opening

    private var opened: Task<Void, Never>?

    /// Only once, however often it is asked for. After a crash during a workout watchOS asks twice at the same time, and
    /// the second time would find the hike that has just gone on, and close it.
    func open() async {
        let opened = opened ?? Task { await openTrails() }
        self.opened = opened
        await opened.value
    }

    private func openTrails() async {
        // Before any hike can come.
        let looking = Task { await workout.recover() }
        recovering = looking
        do {
            let unfinished = store.all().filter { $0.endedAt == nil }
            var edition = try await library.open(isHiking: !unfinished.isEmpty)
            // Before anything for the screens, so that no fix is lost.
            await resume(unfinished, in: edition)
            if !unfinished.isEmpty, session == nil, forgotten == nil { edition = await library.hikeEnded() ?? edition }
            (places, placesEdition) = (await edition.places(), edition.number)
            // With the first list, so that nothing moves there.
            await own.read(isHiking: sender.isHiking)
            hasLeftNewerAside = notes?.hasAsideNewer(than: edition.number) ?? false
            beginFirstSteps()
            state = .ready(edition)
            settle()
            companion.begin(for: self)
            #if DEBUG
                if let id = UserDefaults.standard.string(forKey: "otherTrail") {
                    OtherDevice.inTheApp?.trail = try await edition.hike(id, withHeights: true)
                }
            #endif
        } catch {
            state = .failed(error.localizedDescription)
        }
        // Any that has its workout is sent right away.
        sender.activate()
        sender.send()
        let withoutWorkout = withoutWorkout().map(\.id)
        Task {
            await settleWorkout(looking)
            await findWorkouts(of: withoutWorkout)
        }
        // Those that came just before the app was closed.
        await takeTrails()
    }

    // MARK: Staying open

    /// The app has come to the front, or is in the background now, where watchOS ends apps whenever it likes.
    func app(isInFront: Bool) {
        notes?.app(isInFront: isInFront)
        guard isInFront != self.isInFront else { return }
        self.isInFront = isInFront
        guard case .ready = state, !isSettled else { return }
        settling?.cancel()
        Task { if self.isInFront { await willShowList() } else { settle() } }
    }

    /// The hiker comes to the list of trails, or comes back to it, and has not seen for a moment what is on it now.
    private func willShowList() async {
        // One that has begun before may not end the notes that begin here.
        settling?.cancel()
        await settling?.value
        if isInFront, case .ready(let edition) = state, !isHikeShown {
            await library.willBeShown(edition.number)
            own.willBeShown()
        }
        settle()
    }

    /// What the list of trails shows from now on. Nil when it isn't on the screen any more.
    func shows(_ shown: Shown?) {
        guard shown != self.shown else { return }
        self.shown = shown
        if shown != nil, !isSettled { settle() }
    }

    private var isHikeShown: Bool { session.map { !$0.isEnded } ?? false }

    /// The work that this note is about is over. What came of it is on the screen now, or soon, and drawing it can stop the app too. So
    /// the note goes on, and `settle` ends it. Work of which nothing comes to the screen ends its note itself.
    private func willBeSeen(_ step: StepNotes.Step?, on screen: Screen) {
        if let step { unseen.append((step, screen)) }
        settle()
    }

    /// To be called whenever something new is done, and whenever the screen shows something else. A note is about one piece of work. It
    /// ends once that is over **and** what came of it was on the screen for a moment, or the app isn't on the screen after it.
    ///
    /// So each call begins the moment anew, and nothing that comes during it can be ended by it: work that is under way isn't in `unseen`,
    /// and an edition or a list is asked for by its name. What isn't on the screen by then waits for the next call.
    private func settle() {
        // Before that nothing is on the screen.
        guard notes != nil, case .ready = state else { return }
        isSettled = false
        let before = settling
        before?.cancel()
        settling = Task {
            // Never two at the same time.
            await before?.value
            if isInFront { try? await Task.sleep(for: moment) }
            guard !Task.isCancelled, case .ready(let edition) = state else { return }
            if isInFront, !isHikeShown {
                await settleList(edition.number)
            } else {
                // Off the screen, or a hike is on it. Of that all was seen, but nothing of any list.
                for (step, _) in unseen { step.end() }
                unseen = []
                own.isNotShown()
                await library.wasShown(edition.number, isSure: false)
            }
            if case .ready(let edition) = state {
                hasLeftNewerAside = notes?.hasAsideNewer(than: edition.number) ?? false
            }
        }
    }

    /// The hiker looks at the list, or at something that lies over it.
    private func settleList(_ edition: Int) async {
        let shown = shown
        let hasAll = shown?.edition == edition
        // The hike it was about is over.
        for (step, screen) in unseen where hasAll || screen == .hike { step.end() }
        unseen.removeAll { hasAll || $0.where == .hike }
        isSettled = hasAll && shown?.own == own.word
        if let word = shown?.own { await own.wasShown(word) }
        if hasAll { await library.wasShown(edition, isSure: true) }
    }

    /// What the iPhone says about a hike. The first word after opening and a large one are noted. They come every few seconds, so
    /// when one has stopped the app, none is read any more that day: the hike goes on on the iPhone, and the watch can be used.
    /// - Parameter contact: Of the companion, when it came. The app can have been opening since then.
    private func hear(_ word: Data, arrived contact: Int?) async {
        guard let notes else { return await companion.hear(word, arrived: contact) }
        let day = StepNotes.Thing(.word, "day\(Int64(Date.now.timeIntervalSince1970 / 86_400))")
        if notes.isAside(day) { return }
        guard !hasHeard || word.count > 4096 else { return await companion.hear(word, arrived: contact) }
        let step = notes.begin(.hear, [day], needsTwo: true)
        await companion.hear(word, arrived: contact)
        hasHeard = true
        step.end()
    }

    private static func thing(_ recording: HikeRecording) -> StepNotes.Thing { .init(.hike, recording.id.uuidString) }

    private func withoutWorkout() -> [HikeRecording] {
        store.all().filter { $0.endedAt != nil && $0.healthWorkout == nil }
    }

    /// What Health couldn't tell before, such as on a locked watch.
    private var unsure: Set<HikeRecording.ID> = []

    /// Health can have had the workout before that was noted here. Only once that is clear is the hike let go.
    private func findWorkouts(of hikes: some Sequence<HikeRecording.ID>) async {
        for hike in hikes {
            do {
                if let found = try await workout.saved(as: hike) { try note(found, of: hike) }
                unsure.remove(hike)
                sender.release(hike)
            } catch {
                unsure.insert(hike)
            }
        }
    }

    /// On its way to or from the screen, and whenever watchOS wakes the app for the hikes that wait.
    func sendWaiting() async {
        await open()
        mayNotify = await Announcer.mayNotify()
        sender.send()
        await findWorkouts(of: unsure)
    }

    /// Goes on with a hike that was cut off by a crash, a restart or an empty battery, as on the phone: by itself for an
    /// hour, and then only after asking.
    private func resume(_ recordings: [HikeRecording], in edition: Edition) async {
        for unfinished in recordings {
            // One that came from the iPhone and has stopped the app twice only goes on when the hiker says so. One of the watch
            // itself goes on whatever was.
            let isHanded = unfinished.writer == .phone
            if isHanded, notes?.isAside(Self.thing(unfinished)) == true, session == nil, forgotten == nil {
                forgotten = unfinished
                continue
            }
            let step = isHanded ? notes?.begin(.follow, [Self.thing(unfinished)], needsTwo: true) : nil
            guard let way = await way(of: unfinished, in: edition) else {
                if close(unfinished), !unfinished.began(on: edition) { problem = unfinished.endedOnOtherTrails }
                step?.end()
                continue
            }
            if session == nil, forgotten == nil {
                // One that the iPhone records can go on there all along.
                if unfinished.writer != .phone, (try? await Self.isRecent(unfinished, in: store)) != true {
                    Self.log.notice("Asks about a hike that was never ended")
                    forgotten = unfinished
                    continue
                }
                await resume(way.recording, on: way.hike)
                if session != nil {
                    willBeSeen(step, on: .hike)
                    continue
                }
            }
            close(unfinished)
            step?.end()
        }
    }

    #if DEBUG
        /// A UI test can't fill the disk, so with `losesItsTrail` a hike that starts loses its trail the next time the app opens. That is noted
        /// at the start, as watchOS opens the app again without what the test gave it.
        private static let lostByATest = "lostByATest"
    #endif

    private typealias Way = (recording: HikeRecording, hike: Hike)

    /// What it goes on as. Nil when it can't.
    ///
    /// On a full watch there is no room to keep the trail beside a hike, and then the edition it began on is all there is. When that has
    /// stopped the app, the hiker is still walking, so the watch goes on recording, as without a trail.
    private func way(of recording: HikeRecording, in edition: Edition) async -> Way? {
        // For as long as it lasts, whatever is there by now: the hiker was told so at each start, and is told again.
        if recording.hasLostTrail == true { return (recording, .withoutTrail(named: recording.hikeName)) }
        #if DEBUG
            if UserDefaults.standard.string(forKey: Self.lostByATest) == recording.id.uuidString {
                UserDefaults.standard.removeObject(forKey: Self.lostByATest)
                return (recording.withoutTrail, .withoutTrail(named: recording.hikeName))
            }
        #endif
        if let hike = await hike(of: recording, in: edition) { return (recording, hike) }
        guard recording.writer != .phone, !recording.began(on: edition), let number = recording.edition,
            notes?.isAside(.edition(number)) == true
        else { return nil }
        return (recording.withoutTrail, .withoutTrail(named: recording.hikeName))
    }

    private func hike(of recording: HikeRecording, in edition: Edition) async -> Hike? {
        // As it was when it began, wherever that was.
        if let hike = await Self.handed(recording, in: store) { return hike }
        // On others it would be led and warned wrongly.
        if !recording.began(on: edition) { return nil }
        if recording.hasNoTrail { return .withoutTrail(named: recording.hikeName) }
        // Along its route, and not on all trails there.
        if let route = recording.route {
            let plan = await own.plan(route, in: edition)
            if plan.isReady || !plan.along.isEmpty { return plan.hike }
        }
        return try? await edition.hike(recording.hikeID, withHeights: true)
    }

    @concurrent
    private static func handed(_ recording: HikeRecording, in store: HikeStore) async -> Hike? {
        (try? store.paper(of: recording.id)?.value(HandedHike.self))?.hike
    }

    /// The workout goes on without the app. Takes it back for the hike it belongs to. The hike doesn't wait for that.
    private func settleWorkout(_ looking: Task<Double?, Never>) async {
        await waitForHealth { _ = await looking.value }
        let isThere = await looking.value != nil
        recovering = nil
        Self.log.notice("Workout to take back: \(isThere)")
        if let session, !session.isEnded {
            // Health can have taken long enough for the next hike to be under way.
            await accompany(session)
        } else if isThere {
            let hike = store.all().first(where: workout.isOf)
            // One that was never ended waits for the hiker, or is just about to go on.
            if let hike, hike.endedAt == nil, forgotten?.id == hike.id || isBeginning { return }
            await endWorkout(of: hike)
        }
    }

    /// Ends the workout that runs, which can be cut off between saving the hike and saving its workout.
    /// - Parameter hike: What it is of. Nil when that is on the iPhone by now, which has saved it in Health itself if it may.
    private func endWorkout(of hike: HikeRecording?) async {
        if let hike, hike.endedAt != nil { await saveWorkout(of: hike) } else { workout.discard(nil) }
    }

    /// Health has one workout at a time. The one of another hike is saved first, and that hike is over.
    private func makeWay(for session: HikeSession) async {
        // By now that can be the one of a hike that began even later.
        guard workout.isRunning,
            ![session, self.session].contains(where: { $0.map { workout.isOf($0.recording) } ?? false })
        else { return }
        let other = store.all().first(where: workout.isOf)
        if let other, other.endedAt == nil { close(other) }
        await endWorkout(of: other.flatMap { store.saved($0.id) })
    }

    /// The heart rate as last measured during this hike, which can be a while ago. Nil without a workout or a measurement.
    var heart: HeartRate? { workout.isRunning ? companion.heart : nil }

    /// Comes back without the workout when Health takes too long. It then joins the hike as soon as it can.
    private func accompany(_ session: HikeSession) async {
        workout.onHeart = { [weak self] in self?.companion.measured($0, of: $1) }
        let beginning = Task {
            // The last one comes first, or Health would end it unsaved. Not for good, if only that hangs.
            if let recovering { _ = await soon(.seconds(10)) { await recovering.value } }
            await makeWay(for: session)
            await workout.begin { self.session === session && !session.isEnded ? session.recording : nil }
            hasChanged()
        }
        await waitForHealth { await beginning.value }
    }

    /// For so long at most. During a hike it then says that Health doesn't answer.
    private func waitForHealth(_ work: @escaping @Sendable () async -> Void) async {
        if await soon(.seconds(5), work) == nil, let session, !session.isEnded { workout.isLate() }
    }

    /// Reads the whole recording, so off the main thread.
    @concurrent
    private static func isRecent(_ recording: HikeRecording, in store: HikeStore) async throws -> Bool {
        try store.isRecent(recording, at: Date.now.timeIntervalSince1970)
    }

    private func resume(_ recording: HikeRecording, on hike: Hike) async {
        do {
            session = try await HikeSession.resume(recording, hike: Self.tested(hike), store: store, places: source())
            hikeBegins()
            Self.log.notice("The hike goes on")
        } catch {
            Self.log.error("The hike can't go on: \(error)")
            problem = "Couldn’t go on with your hike. \(error.localizedDescription)"
        }
    }

    /// For UI tests the signed ways around a closed part are closed too, as every real one has them. Where a hiker can
    /// still turn off before the closed part, nobody is told to turn around.
    private static func tested(_ hike: Hike) -> Hike {
        #if DEBUG
            guard UserDefaults.standard.bool(forKey: "withoutReroutes") else { return hike }
            var hike = hike
            for i in hike.sections.indices where hike.sections[i].kind == .reroute { hike.sections[i].kind = .closed }
            return hike
        #else
            return hike
        #endif
    }

    func goOn(with recording: HikeRecording) async {
        // It is open all along, as the iPhone had recorded it.
        if session?.id == recording.id { return companion.goOnAlone() }
        // One from the iPhone is just coming. It closes this one, or the hiker is asked again.
        if session == nil, isBeginning { return forgotten = recording }
        guard session == nil, case .ready(let edition) = state else { return }
        isBeginning = true
        defer { isBeginning = false }
        await releasing?.value
        guard let way = await way(of: recording, in: edition) else { return }
        await resume(way.recording, on: way.hike)
        guard let session else { return }
        companion.began(session)
        await library.hikeBegan(in: [])
        await accompany(session)
    }

    /// Ends and saves a hike that does not go on.
    func finish(_ recording: HikeRecording) async {
        if let session, session.id == recording.id {
            if session.endWhereLastHeard() { keep(session) }
            return
        }
        close(recording)
        // The next one can be under way.
        if session?.isEnded != false { await release() }
        if let closed = store.saved(recording.id), closed.endedAt != nil { await saveWorkout(of: closed) }
        sender.send()
        // One from the iPhone can be under way by now.
        await accompanyNext()
    }

    /// Only one that is still there, and open. It can have been deleted or ended on the iPhone since the hiker was asked about it.
    /// - Returns: False when it could not be saved.
    @discardableResult
    private func close(_ recording: HikeRecording) -> Bool {
        guard let recording = store.saved(recording.id), recording.endedAt == nil else { return false }
        Self.log.notice("Closes a hike that was never ended")
        do {
            try store.close(recording)
            return true
        } catch {
            problem = "Couldn’t save \(recording.yourHike). \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Trails and closures

    /// Uses what the iPhone has sent, if it is newer and whole. Never during a hike: it waits until that has ended.
    func takeTrails() async {
        guard case .ready = state else { return }
        if case .new(let edition) = await library.unpackParcels() { await use(edition) }
        let before = own.word
        let ownWord = await own.read(isHiking: sender.isHiking)
        if own.word != before { settle() }
        if case .ready(let edition) = state, let word = await library.word {
            let screen = HikeScreen.choice.isChosen ? HikeScreen.choice.value : nil
            let maps = await shelf.word(for: edition, isOn: sender.wantsMaps.value)
            sender.say(
                WatchWord(
                    trails: word, own: ownWord, aside: AsideWord(notes?.aside ?? []), screen: screen, maps: maps))
        }
        takeMaps()
    }

    /// Checks the maps that have come, and removes those of no use. Nobody waits for it, and nothing of it is on the main thread. Never during a
    /// hike: what comes then lies there until it has ended.
    private func takeMaps() {
        guard case .ready = state, !sender.isHiking else { return }
        hasMoreMaps = true
        guard takingMaps == nil else { return }
        takingMaps = Task(priority: .utility) {
            var isOther = false
            while hasMoreMaps, !sender.isHiking, case .ready(let edition) = state {
                hasMoreMaps = false
                let hasChanged = try? await shelf.tidy(for: edition, isOn: sender.wantsMaps.value)
                // A hike has begun.
                guard let hasChanged else { break }
                if hasChanged { mapTrails.landHasChanged() }
                isOther = isOther || hasChanged
            }
            takingMaps = nil
            // A hike has begun, and has ended already.
            if hasMoreMaps { return takeMaps() }
            guard isOther, !sender.isHiking else { return }
            // Says what is there now. It comes back here once, and then nothing is new.
            await takeTrails()
            sender.hasTakenMap()
        }
    }

    /// From now on nothing but the hike is done.
    private func hikeBegins() {
        sender.isHiking = true
        takingMaps?.cancel()
    }

    private func sayScreen() async { if !sender.isHiking { await takeTrails() } }

    /// What is here already can have a closure on the way of this hike, and after its beginning it would wait until the end.
    /// Nobody is kept from a hike for long by that: then it begins with what is in use, as if the rest had not come yet.
    private func takeTrailsBeforeAHike(until limit: ContinuousClock.Instant? = nil) async {
        var isDone = false
        Task {
            await takeTrails()
            isDone = true
        }
        let end = min(limit ?? .now + .seconds(20), .now + .seconds(20))
        while !isDone, !Task.isCancelled, .now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// To be waited for when the iPhone has woken the app.
    func takeFromPhone() async {
        await open()
        await sender.takeAnswers()
        await takeTrails()
        await takingMaps?.value
    }

    /// The hike is over. What has waited for that is used now.
    private func release() async {
        let edition = await library.hikeEnded()
        sender.isHiking = false
        // The list comes next, and the app can have opened with the hike.
        if !isSettled { await willShowList() }
        if let edition { await use(edition) }
        await takeTrails()
    }

    /// Shows a newer edition on every screen.
    private func use(_ edition: Edition) async {
        guard case .ready(let old) = state, edition.number > old.number else { return }
        let place = nearby.place
        let hikes = place == nil ? [] : await sort(edition.hikes, place)
        let places = await edition.places()
        // Another one can have come meanwhile.
        guard case .ready(let old) = state, edition.number > old.number else { return }
        (nearby, self.places) = (Order(hikes: hikes, place: place, edition: edition.number), places)
        placesEdition = edition.number
        if place != nil { sorted = edition.number }
        hasLeftNewerAside = notes?.hasAsideNewer(than: edition.number) ?? false
        state = .ready(edition)
        settle()
    }

    /// Sorts the trails from where the hiker is now.
    /// - Parameter found: Only in tests, which have no GPS.
    func sortTrails(from found: Coordinate? = nil) async {
        guard case .ready(let edition) = state, let place = found ?? whereabouts.place,
            place != nearby.place || edition.number != nearby.edition
        else { return }
        // Only until they were shown once: after that the same was done before.
        let isFirst = sorted != edition.number
        let step = isFirst ? await library.willBeSorted(edition) : nil
        let hikes = await sort(edition.hikes, place)
        // Only the last place counts, and only the newest edition.
        guard !Task.isCancelled, case .ready(let now) = state, now.number == edition.number else {
            step?.end()
            return
        }
        nearby = Order(hikes: hikes, place: place, edition: edition.number)
        guard isFirst else { return }
        sorted = edition.number
        willBeSeen(step, on: .list)
    }

    /// Goes over every point of every trail, so off the main thread.
    @concurrent
    private static func sorted(_ hikes: [Hike], from place: Coordinate?) async -> [Nearby] { hikes.sorted(from: place) }

    // MARK: Starting

    /// What watchOS asks about, one after the other: Health has several pages, so it comes last.
    enum Permission { case location, notifications, health }

    /// What nobody has answered yet. The notifications are asked for with the workout allowed too: another app can end that
    /// on the trail, and with the wrist down it is too late to ask.
    nonisolated static func unanswered(
        location: CLAuthorizationStatus, notifications: UNAuthorizationStatus, health: Bool
    ) -> [Permission] {
        (location == .notDetermined ? [.location] : []) + (notifications == .notDetermined ? [.notifications] : [])
            + (health ? [.health] : [])
    }

    private func unanswered() async -> [Permission] {
        Self.unanswered(
            location: CLLocationManager().authorizationStatus, notifications: await Announcer.status(),
            health: await workout.hasToAsk())
    }

    /// One tap at the trailhead. Asks first where the phone does too.
    /// - Parameters:
    ///   - hike: As the hiker has seen it, which can be in outline.
    ///   - isWarned: The hiker knows that something is closed.
    ///   - counted: The Action button has picked the hike, so neither that nor what a list says of it was on the screen. That is said
    ///     first.
    func start(_ hike: Hike, isWarned: Bool = false, as counted: Counted? = nil) {
        guard starting == nil else { return }
        self.counted = counted
        run(hike) { [self] in
            if let counted, await !isStillTheOne(hike, as: counted) { return goToList() }
            // Only all of it knows the parking, where a hike can begin too.
            guard case .ready(let edition) = state, let known = await full(hike, in: edition) else { return }
            let (hike, notice) = (known.hike, known.notice)
            await whereabouts.look(for: hike)
            if Task.isCancelled { return }
            if whereabouts.isTooFar(from: hike) == true {
                ask = .tooFar(hike)
            } else if let counted, known.isDoubted, known.said != counted.said {
                // Something else than what the hiker has just read.
                if counted.said != nil { return goToList() }
                self.counted?.said = known.said
                ask = .unseen(hike, notice, known.doubts)
            } else if !isWarned, notice.asksFirst {
                ask = .warned(hike, notice)
            } else {
                let hasToAsk = await !unanswered().isEmpty
                // Nothing comes up any more once the button has given up.
                if counted != nil, Task.isCancelled { return }
                if hasToAsk { ask = .permission(hike) } else { await begin(hike, as: counted) }
            }
        }
    }

    /// The hiker has read what there is to know of the hike, and has said "Start hike" to it.
    func startAsAsked(_ asked: Ask) {
        ask = nil
        // The one that the Action button has picked still has to be the only one. The hiker may take their time.
        guard case .unseen = asked else { return start(asked.hike, isWarned: true) }
        counted?.until = nil
        start(asked.hike, isWarned: true, as: counted)
    }

    /// A hike without a trail, right where the hiker is.
    func startWithoutTrail() {
        let hike = Hike.withoutTrail(named: HikeSession.noName)
        guard starting == nil else { return }
        counted = nil
        run(hike) { [self] in if await !unanswered().isEmpty { ask = .permission(hike) } else { await begin(hike) } }
    }

    /// After the hiker has said that watchOS may ask.
    func allowAndStart(_ hike: Hike) {
        counted?.until = nil
        run(hike) { [self] in
            if !Whereabouts.isAllowed {
                if hike.hasNoTrail {
                    await whereabouts.lookBriefly(asking: true)
                } else {
                    await whereabouts.look(for: hike, asking: true)
                }
            }
            if Task.isCancelled { return }
            if !hike.hasNoTrail, whereabouts.isTooFar(from: hike) == true { return ask = .tooFar(hike) }
            await Announcer.ask()
            await workout.ask()
            await begin(hike, as: counted)
        }
    }

    private func cancelStart() { steps?.cancel() }

    /// The hiker has left the page of a hike, and nothing starts any more. The Action button has left it too, for the hike it starts.
    func hasLeftPage() { if session == nil, ask == nil, !isStartedByButton { cancelStart() } }

    private func run(_ hike: Hike, _ work: @escaping () async -> Void) {
        guard starting == nil else { return }
        starting = hike.startID
        steps = Task {
            await work()
            (starting, isStartedByButton) = (nil, false)
        }
    }

    /// - Parameters:
    ///   - hike: As the hiker has seen it.
    ///   - counted: Then it only begins when it is still the only one.
    func begin(_ hike: Hike, as counted: Counted? = nil) async {
        await takeTrailsBeforeAHike()
        // One from the iPhone can be coming right now. That is shown in a moment.
        guard session == nil, !isBeginning, !Task.isCancelled else { return }
        (isBeginning, isBeginningByButton) = (true, counted != nil)
        defer { (isBeginning, isBeginningByButton) = (false, false) }
        await releasing?.value
        // From here on nothing changes under the hike.
        hikeBegins()
        await library.hikeBegan(in: [])
        await record(hike, as: counted)
        guard let session else { return await release() }
        companion.began(session)
    }

    private struct Known {
        let hike: Hike
        let notice: NoticeText
        let doubts: [Doubt]
        /// A list says something about it.
        var isDoubted: Bool { notice.asksFirst || notice.brief != nil || !doubts.isEmpty }
        /// All that the hiker is told of it before it starts.
        var said: [String] { [notice.title, notice.text] + doubts.flatMap { [$0.title, $0.text] } }

        init(_ hike: Hike) { (self.hike, notice, doubts) = (hike, NoticeText(hike), Doubt.all(hike)) }
        init(_ plan: RoutePlan) { (hike, notice, doubts) = (plan.hike, NoticeText(plan), Doubt.all(plan)) }
    }

    /// All of a hike from the edition in use, if its closures are still those the hiker has seen.
    private func full(_ seen: Hike, in edition: Edition) async -> Known? {
        if seen.hasNoTrail { return Known(seen) }
        if let route = seen.route { return await full(route, seen, in: edition) }
        do {
            // Only the one that is walked has its heights: reading them takes longer.
            guard let hike = try await edition.hike(seen.id, withHeights: true) else {
                problem = "This trail isn’t in our data any more."
                return nil
            }
            guard hike.hasSameClosures(as: seen), hike.access.status != .closed else {
                problem = "The closures on this trail have just changed. Look at them before you start."
                return nil
            }
            return Known(hike)
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
            return nil
        }
    }

    /// The same for a route, from its line as it was saved: a trail can have moved as well.
    private func full(_ route: Route, _ seen: Hike, in edition: Edition) async -> Known? {
        guard let saved = own.list.route(route.id) else {
            problem = "This route isn’t on your iPhone any more."
            return nil
        }
        let plan = await own.plan(saved, in: edition)
        guard plan.isReady else {
            problem = "This route can’t be walked now. Open it again to see why."
            return nil
        }
        guard plan.hike.hasSameClosures(as: seen), plan.route.line == route.line else {
            problem = "This route or the closures on it have just changed. Look at it before you start."
            return nil
        }
        return Known(plan)
    }

    private func record(_ hike: Hike, as counted: Counted?) async {
        guard let edition = await library.edition else { return }
        await use(edition)
        if let counted {
            // A list that is just being read is there after this, and during a hike no other one comes.
            await own.read(isHiking: true)
            let isStillIt = await isStillTheOne(hike, as: counted)
            // The button has given up, or the hiker has.
            if Task.isCancelled { return }
            if !isStillIt { return goToList() }
        }
        // Once more against the closures, right before anyone is led along it.
        guard let hike = await full(hike, in: edition)?.hike else { return }
        do {
            let isThere = whereabouts.isTooFar(from: hike) == false
            if let counted {
                // The last look at both, whatever was found before. A hike from the iPhone waits in `follow` until this one is given up.
                if let until = counted.until, .now >= until { return }
                if companion.knowsOfOneThere { return goToList() }
            }
            let started = try await HikeSession.start(
                Self.tested(hike), from: edition, isThere: isThere, pace: sender.pace, store: store,
                places: source())
            session = started
            #if DEBUG
                if UserDefaults.standard.bool(forKey: "losesItsTrail") {
                    UserDefaults.standard.set(started.id.uuidString, forKey: Self.lostByATest)
                }
            #endif
            // Recording doesn't wait for it.
            await accompany(started)
            mayNotify = await Announcer.mayNotify()
        } catch is CancellationError {
            // The hiker has gone back.
        } catch {
            problem = "Couldn’t start recording. \(error.localizedDescription)"
        }
    }

    // MARK: The Action button

    /// Each time the Action button leads to the list. The screen it is about goes there.
    private(set) var listCalls = 0
    /// The same for the hike.
    private(set) var hikeCalls = 0
    @ObservationIgnored private var isStartedByButton = false
    @ObservationIgnored private var isLookingForButton = false
    /// watchOS wants an answer after 30 s. Tests don't wait that long.
    @ObservationIgnored var answers = Duration.seconds(25)

    /// What begins where the hiker stands, and with which trails and routes that was counted.
    struct Counted {
        let place: Coordinate
        let edition: Int
        let own: OwnList
        let here: ActionPress.Here
        /// Later than this it doesn't start. Nil once the hiker has answered a question, as watchOS doesn't wait any more then.
        var until: ContinuousClock.Instant?
        /// What the hiker was told of the hike, and asked about.
        var said: [String]?
    }
    /// For the hike that the button has picked, until another one is started. A question of watchOS can come before its beginning.
    @ObservationIgnored private(set) var counted: Counted?

    private var hiking: ActionPress.Hiking {
        guard let session else { return .none }
        if session.isSaved { return .saved }
        // As the button on the screen: that is not there without GPS, and takes no taps while the iPhone is asked.
        let hasButton = session.issue == nil && !session.isEnded && !companion.isWaiting
        return .underWay(
            isPaused: session.recording.isPaused, isGoingBack: session.wantsWayBack,
            offersWayBack: hasButton && session.guidance.offersWayBack)
    }

    /// Returns once it is done, or once the hiker has to say something.
    /// - Parameter found: Only in tests, which have no GPS.
    func press(_ press: ActionPress, at found: Coordinate? = nil) async {
        let begun = ContinuousClock.now
        func isOver() -> Bool { Task.isCancelled || .now >= begun + answers }
        // A hike that was cut off goes on first, so that none begins beside it.
        await open()
        var here: ActionPress.Here?
        var counted: Counted?
        while true {
            var isBusy = isAsking || firstStep != nil || starting != nil || isBeginning || isLookingForButton
            if case .ready = state {} else { isBusy = true }
            let answer = press.answer(hiking, isBusy: isBusy, here: here)
            Self.log.notice("Action button: \(answer.name)")
            switch answer {
            case .look:
                isLookingForButton = true
                counted = await look(at: found, until: begun + answers)
                counted?.until = begun + answers
                isLookingForButton = false
                // Nothing when nobody can tell, such as while the watch may not know where the hiker is, or can't tell in time.
                here = isOver() ? .init() : counted?.here ?? .init()
                // Meanwhile a hike can have come from the iPhone.
                continue
            case .start(let hike):
                goToList()
                isStartedByButton = true
                start(hike, as: counted)
                while starting != nil, !isOver() { try? await Task.sleep(for: .milliseconds(20)) }
                // After that watchOS has said that it didn't work, so nothing begins any more. What is asked or recorded by now stays.
                if starting != nil, session == nil, ask == nil { cancelStart() }
            case .choose: goToList()
            case .leadBack:
                session?.lead(back: true)
                hikeCalls += 1
            case .showHike: hikeCalls += 1
            case .stay: break
            }
            return
        }
    }

    private func goToList() {
        if session?.isSaved == true { close() }
        listCalls += 1
    }

    /// Nil when nobody can tell.
    private func look(at found: Coordinate?, until end: ContinuousClock.Instant) async -> Counted? {
        // A press can open the app, and the iPhone hasn't said yet whether a hike is under way there.
        async let isFree = companion.isFreeToStart(until: end)
        // With all that is here already. It can bring another route that begins here.
        async let taken: Void = takeTrailsBeforeAHike(until: end)
        async let exact = found == nil ? whereabouts.lookExactly() : nil
        let (mayStart, _, place) = await (isFree, taken, exact)
        guard mayStart, let place = found ?? place else { return nil }
        return await count(at: place)
    }

    func count(at place: Coordinate) async -> Counted? {
        guard case .ready(let edition) = state else { return nil }
        let list = own.list
        guard let hikes = try? await edition.hikes(beginningAt: place) else { return nil }
        let routes = list.routes.filter { $0.line.first.map { $0.distance(to: place) <= Hike.atStart } ?? false }
        var route: Hike?
        // Only the only one can start, and right after the app has opened nobody has looked at its closures yet.
        if hikes.isEmpty, routes.count == 1 {
            let plan = await own.plan(routes[0], in: edition)
            if plan.isReady { route = plan.hike }
        }
        return Counted(
            place: place, edition: edition.number, own: list,
            here: .init(hikes: hikes, routes: routes.count, route: route, isListFirst: hasLeftNewerAside))
    }

    /// Whether `hike` is the only one that begins there with what is in use now, and there is nothing to say of it that the
    /// hiker wasn't told.
    private func isStillTheOne(_ hike: Hike, as counted: Counted) async -> Bool {
        guard case .ready(let edition) = state else { return false }
        if edition.number == counted.edition, own.list == counted.own, hasLeftNewerAside == counted.here.isListFirst {
            return true
        }
        guard let here = await count(at: counted.place)?.here,
            case .start(let only) = ActionPress.startHike.answer(.none, isBusy: false, here: here),
            only.startID == hike.startID, only.route?.line == hike.route?.line, only.hasSameClosures(as: hike),
            let known = await full(only, in: edition)
        else { return false }
        return !known.isDoubted || known.said == counted.said
    }

    // MARK: On the trail

    /// What is wrong with the hike under way, apart from what the face says.
    var problems: [String] { [session?.saveProblem].compactMap(\.self) }
    /// Its trail couldn't be opened any more. This stands on the page of the buttons for as long as the hike lasts.
    var lostTrail: String? { session?.recording.hasLostTrail == true ? HikeRecording.lostTrail : nil }
    var healthProblem: String? { workout.problem?.text(mayNotify: mayNotify) }

    func pause() {
        session?.pause()
        hasChanged()
    }

    func goOn() {
        session?.goOn()
        hasChanged()
    }

    /// The workout has the same breaks as the hike.
    func hasChanged() {
        guard let session, !session.isEnded else { return }
        let isAccompanied = workout.isOf(session.recording)
        if isAccompanied { if session.recording.isPaused { workout.pause() } else { workout.goOn() } }
        companion.has(workout: isAccompanied)
    }

    /// Saves the hike first. Its workout comes after, and only then is it sent to the iPhone.
    func end() {
        guard let session else { return }
        if session.asksOther { return companion.ask(for: .end) }
        if session.end() { keep(session) }
    }

    /// It has ended, here or on the iPhone.
    private func keep(_ session: HikeSession) {
        let recording = session.recording
        // Right now, or it could be sent before the task begins.
        sender.hold(recording.id)
        Task {
            await saveWorkout(of: recording)
            await accompanyNext()
        }
        releasing = Task { await release() }
    }

    /// A hike can go on again, or the next one have begun, while Health still had the workout of the last one.
    private func accompanyNext() async {
        if let session, !session.isEnded, !workout.isRunning { await accompany(session) }
    }

    private func saveWorkout(of recording: HikeRecording) async {
        sender.hold(recording.id)
        if workout.isOf(recording) {
            let track = (try? await Self.track(of: recording, in: store)) ?? []
            if let saved = await workout.finish(recording, track: track) {
                do {
                    try note(saved, of: recording.id)
                    return sender.release(recording.id)
                } catch {
                    // Such as on a full watch. It is found again below, or later.
                }
            }
        }
        await findWorkouts(of: [recording.id])
    }

    /// Never brings back a hike that is on the iPhone by now. That learns of the workout then.
    private func note(_ workout: UUID, of hike: HikeRecording.ID) throws {
        if try !store.note(workoutOfWatch: workout, of: hike) { sender.tell(workout, of: hike) }
    }

    @concurrent
    private static func track(of recording: HikeRecording, in store: HikeStore) async throws -> [GPSFix] {
        try store.track(of: recording)
    }

    /// Ends the hike without keeping it.
    func discard() {
        guard let session else { return }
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
        workout.discard(session.recording)
        self.session = nil
        if ask?.id == "follow" { ask = nil }
        releasing = Task { await release() }
    }

    /// The hiker has seen what was saved.
    func close() { session = nil }
}

extension HikeRecording {
    /// Never that it will warn: it only knows the closures of an older edition now.
    fileprivate var goesOnWithoutTrail: String {
        "The trails for your hike on \(hikeName) couldn’t be opened. TrailGood goes on recording, and knows the way you came. It can’t lead you along the trail now, and may not warn you of closed parts. Follow posted signs."
    }

    /// The same, in as few words as it can be said.
    fileprivate static var lostTrail: String {
        "The trails for this hike couldn’t be opened. TrailGood can’t lead you along the trail, and may not warn you of closed parts. Follow posted signs."
    }
}

// MARK: On the iPhone and the watch

extension WatchModel: HikeHost {
    var trails: Edition? { if case .ready(let edition) = state { edition } else { nil } }

    /// It is either in front, or a workout keeps it running.
    var mayLocate: Bool { workout.isRunning || WKApplication.shared().applicationState == .active }

    /// The iPhone has opened the app, as a hike has started there.
    func wake() async {
        await open()
        await sender.takeAnswers()
        companion.hello()
    }

    func follow(_ copy: HikeCopy, on handed: HandedHike) async throws {
        // The one that the Action button is about to start gives way.
        if isBeginningByButton, session == nil { cancelStart() }
        while isBeginningByButton { try await Task.sleep(for: .milliseconds(20)) }
        await releasing?.value
        // One that begins here meanwhile goes first, and then the two find out about each other.
        guard !isBeginning else { throw CancellationError() }
        // What was saved can still be on the screen.
        if session?.isEnded == true { close() }
        guard session == nil, notes?.isAside(Self.thing(copy.recording)) != true else { throw CancellationError() }
        isBeginning = true
        defer { isBeginning = false }
        let step = notes?.begin(.follow, [Self.thing(copy.recording)], needsTwo: true)
        cancelStart()
        if forgotten?.id == copy.recording.id { forgotten = nil }
        ask = nil
        hikeBegins()
        await library.hikeBegan(in: [])
        do {
            let handed = HandedHike(Self.tested(handed.hike), handed.recording)
            let new = try await HikeSession.follow(copy, on: handed, store: store, places: source())
            guard session == nil else { throw CancellationError() }
            session = new
            // Only one goes on, as when the app opens.
            if let left = forgotten {
                forgotten = nil
                // This one itself, when the hiker has just said that it goes on.
                if left.id != new.id { close(left) }
            }
            willBeSeen(step, on: .hike)
        } catch {
            step?.end()
            if session == nil { await release() }
            throw error
        }
        mayNotify = await Announcer.mayNotify()
        // Nothing the iPhone has asked is asked again. Only what this watch may do nobody else can say.
        if await !unanswered().isEmpty { ask = .permissionToFollow(handed.hike) }
        if let session, !session.isEnded { await accompany(session) }
    }

    /// The hiker has said that watchOS may ask, for a hike that is on this watch already.
    func allowToFollow() async {
        if !Whereabouts.isAllowed { await whereabouts.lookBriefly(asking: true) }
        await Announcer.ask()
        await workout.ask()
        mayNotify = await Announcer.mayNotify()
        if let session, !session.isEnded { await accompany(session) }
    }

    func perform(_ kind: HikeWord.Order.Kind) {
        switch kind {
        case .pause: pause()
        case .goOn: goOn()
        case .end: end()
        case .drop: discard()
        }
    }

    func end(at end: HikeTracker.End, fixes: Int, isGuess: Bool) {
        if let session, session.end(at: end, fixes: fixes, isGuess: isGuess) { keep(session) }
    }

    func hasEnded() { if let session { keep(session) } }

    func leave(isDeleted: Bool) {
        guard let session else { return }
        if forgotten?.id == session.id { forgotten = nil }
        if isDeleted { return delete(session) }
        if session.end(isGuess: true) {
            keep(session)
        } else {
            // On a full watch. What is on it is saved when the app opens next.
            problem = session.saveProblem
            workout.discard(session.recording)
            releasing = Task { await release() }
        }
        self.session = nil
    }

    func askIfStillHiking() { forgotten = session?.recording }

    func say(_ text: String) { problem = text }

    /// With the wrist down only a workout can tap it, or else a notification.
    func announce(_ warning: Warning, given: @escaping @MainActor () -> Void) {
        Announcer.announce(warning, given: given)
    }

    func heard(from hike: HikeSession?) {}
}
