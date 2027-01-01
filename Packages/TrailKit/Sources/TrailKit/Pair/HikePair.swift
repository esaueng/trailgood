import Foundation
import WaterKit

/// One side of a hike that is on the iPhone and the watch at once: what to say to the other one, and what to do about what that
/// says. It keeps no time and sends nothing itself, so that both sides can be tried out together in a test.
///
/// One of the two records the hike, with its GPS, and hands every fix and break to the other in their order. That one adds them to
/// its own copy, so it has all of the hike up to the last contact. Whatever is said rests on a `HikeOutline`: which part was
/// recorded by whom. So nothing is taken twice, and what is missing is asked for.
///
/// When the one that records isn't heard of any more, the other one records from there. Then there are two ways on after a common
/// beginning, and `HikeBranch` says which of them is the hike once they meet again.
public struct HikePair: Sendable {
    /// All in seconds.
    public enum Times {
        /// How often fixes are sent while somebody looks at the other device, and while nobody does.
        static let whenWatched = 3.0
        static let whenNot = 30.0
        /// The heart rate goes along with those. When there are none, it is sent this often, and only while somebody looks.
        static let heart = 5.0
        /// While somebody looks at the hike on the iPhone, it says so again after this long without another word.
        static let looks = 20.0
        /// The watch takes such a word for true no longer than this. So one of them can get lost.
        static let looked = 45.0
        /// Without a word for this long the other one is asked for one.
        static let askAfter = 40.0
        /// The contact is lost after this long without a word, and this long after asking for one.
        public static let lostAfter = 75.0
        static let answerIn = 10.0
        /// Whatever the hiker does here is done by this device itself when the other one doesn't answer for so long.
        static let orderIn = 5.0
        /// The app was asleep when no time was told for so long. Then nobody could answer it either.
        static let asleepAfter = 10.0
        /// The same warning as on the other one is no further from it than this.
        static let sameWarning = 60.0
        /// What wasn't answered is said again after these.
        static let again = [3.0, 6, 12, 30]
        /// After this long nobody knows whether they still hike.
        static let goesOnFor = 3600.0
        /// A hike that couldn't be written, such as on a full device, is tried again after this.
        static let triesAgainAfter = 25.0
    }

    /// How many fixes go at once, and how many bytes of a paper. WatchConnectivity takes some 65 KB.
    static let most = (fixes: 600, alongPaper: 100, bytes: 40_000)
    /// A hike of no more bytes than this goes along unasked, so that it is on the other device at once.
    static let unasked = 16_000
    /// `LaterClosures` of more bytes than this are too many to go along with fixes. Then only some go, and that there are more.
    static let mostClosures = 16_000

    /// The hike was ended on the other device, and the hiker has walked on since.
    public struct LateEnd: Sendable, Hashable {
        public var hike: UUID
        public var at: Double
        public var isDropped: Bool
    }

    /// What to do now. Each one is about one hike, and counts for no other: by the time it is done another one can be open.
    public enum Step: Sendable {
        /// Show this hike and follow it, in place of what there is of it here. One that has ended is saved. Once that is on the
        /// disk it has to be said with `hasTaken`, or else with `couldNotTake`: until then nothing has changed.
        case follow(HikeCopy, HandedHike?)
        /// The other one has recorded this. The hike can have ended with it. That only counts once it is saved, and is said with
        /// `update`. Until then it comes again.
        case append([RawFormat.GPSLine], HikeRecording, HikeWord.Live?)
        /// From here on this device records.
        case takeOver(HikeRecording)
        /// The hiker did this, there, or here while there was no answer.
        case act(HikeWord.Order.Kind, UUID)
        case lead(HikeWord.Way, UUID)
        /// The hike ended there at this time, and hasn't gone on here since.
        case end(at: Double, isGuess: Bool, UUID)
        /// The hiker doesn't want to keep it.
        case drop(UUID)
        case ask(LateEnd)
        /// There has been no contact for so long that nobody knows whether the hike goes on.
        case askIfStillHiking(UUID)
        /// The hike here has only just begun, and the other device has one already. That is shown instead.
        case giveWay(UUID)
        /// The other device has begun another hike, so what there is of this one is all that comes.
        case close(UUID)
        /// It goes on here.
        case resume(HikeRecording)
        case around(Surroundings, UUID)
        /// The other device has newer trails, and more of the way is closed in them.
        case learn(LaterClosures, UUID)

        public var hike: UUID {
            switch self {
            case .follow(let copy, _): copy.recording.id
            case .append(_, let recording, _), .takeOver(let recording), .resume(let recording): recording.id
            case .act(_, let id), .lead(_, let id), .end(_, _, let id), .around(_, let id), .learn(_, let id): id
            case .drop(let id), .askIfStillHiking(let id), .giveWay(let id), .close(let id): id
            case .ask(let end): end.hike
            }
        }
    }

    /// What is saved here of a hike that isn't open.
    public enum Known: Sendable {
        case copy(HikeCopy, HikePaper?)
        case dropped(HikeOutline)
    }

    public let side: HikeSide

    /// All that is only about one hike. With the next hike it begins anew, so nothing of the last one can be left in it.
    private struct OneHike {
        /// The one it is all about. Its copy can still be on its way.
        var id: UUID?
        var copy: HikeCopy?
        /// Somebody has it on a screen here.
        var isOpen = false
        var isKept = false
        /// The hiker is being asked.
        var asksAboutEnd = false
        var papers: [HikePaper] = []
        /// When it was opened here.
        var openedAt = 0.0
        var hasAskedIfStillHiking = false

        /// The way on of the other one, until all of it is here.
        var incoming: (end: UUID, from: Int, lines: [RawFormat.GPSLine])?
        var reading: (tag: HikePaper.Tag, data: Data)?
        /// All of it is here, and is being written in place of `copy`.
        var taking: HikeCopy?
        /// That failed, and is tried again after this time.
        var triesAgainAt = -Double.infinity
        /// Something in the last word isn't on the disk yet. So that word doesn't count as heard, and comes again.
        var isUnsettled = false

        var beats: UUID?
        var losesTo: UUID?
        /// The branch of the other one that this one has gone apart from. It has to hear how far the hiker went here.
        var apartFrom: UUID?

        var order: HikeWord.Order?
        /// Since then the other one can answer that.
        var orderedAt = 0.0
        var took: UUID?
        var actedAt = -Double.infinity
        var way: HikeWord.Way?
        /// The last warnings that the hiker has got here.
        var told: [HikeWord.Told] = []
        /// The last measurement of the watch. Only in here, and gone with the hike.
        var heart: HeartRate?
        /// There was one during this hike, also when it is forgotten by now.
        var hasHeart = false
        /// What is closed on the way by newer trails, of this device or of the other one.
        var closures: LaterClosures?
        /// What of it goes to the other one.
        var saysClosures: (value: LaterClosures, packed: Data)?
    }
    private var my = OneHike()

    /// The hike here, as it is on the disk. It stays for a while after it has ended, for the other one to hear of that.
    public var mine: HikeCopy? { my.copy }
    private var dropped: HikeOutline?

    /// The last thing that was heard, and when.
    private var theirs: HikeWord?
    private var heardAt: Double?
    private var askedAt: Double?
    private var tickedAt: Double?
    /// Nothing was heard for so long that this side goes by itself.
    public private(set) var isLost = false

    private let run = UUID()
    private var number = 0
    private var state = 1
    private var isDue = false
    private var said = (at: -Double.infinity, fixes: 0, times: 0)
    private var saidHeart: HeartRate?
    /// When the other device last said that somebody looks at the hike there. Nil when nobody does, or when the contact was lost since.
    private var lookedAt: Double?
    /// Papers that can't be read here, such as those of a newer app.
    private var unreadable: Set<String> = []

    /// The other device has a hike under way that isn't this one.
    public private(set) var elsewhere: String?

    /// Somebody looks at the hike on the other device, by its last word.
    public var isWatchedThere: Bool { theirs?.isWatched ?? false }
    /// Somebody looks at the hike here.
    public var isWatched = false {
        didSet {
            guard isWatched != oldValue else { return }
            // The iPhone only has it to show it.
            if side == .phone, !isWatched { my.heart = nil }
            changed()
        }
    }
    /// Apple Health gets the hike from here.
    public var hasWorkout = false { didSet { if hasWorkout != oldValue { changed() } } }
    public var live: HikeWord.Live? {
        didSet {
            // Only what is wrong can't wait. The rest goes along.
            if oldValue?.isBlind != live?.isBlind || oldValue?.isNotSaving != live?.isNotSaving { changed() }
        }
    }

    public init(side: HikeSide) { self.side = side }

    private mutating func changed() { (state, isDue, said.times) = (state + 1, true, 0) }

    /// From here on it is all about another hike, or about none.
    private mutating func turn(to id: UUID?) { my = OneHike(id: id) }

    /// The hike that is open, or that the other device was last heard to have ended.
    private func isMine(_ id: UUID) -> Bool { my.copy?.recording.id == id }

    // MARK: What there is

    /// The hike goes on, and the other one records it.
    public var isFollowing: Bool { mine.map { !$0.isOver && $0.recording.writer == side.other } ?? false }
    private var isRecording: Bool { mine.map { !$0.isOver && $0.recording.writer == side } ?? false }
    /// Since when nothing was heard, once that is so long that it matters.
    public var lostSince: Double? { isLost ? heardAt ?? my.openedAt : nil }
    /// Something the hiker did is on its way.
    public var isWaiting: Bool { my.order != nil }
    public var hasHeard: Bool { heardAt != nil }
    /// By the last word, Apple Health gets this hike from the other device.
    public func otherHasWorkout(of id: UUID) -> Bool { theirs?.hasWorkout == true && theirs?.hike?.outline.id == id }

    /// Something is still being fetched, or written, such as a hike that has begun on the other one.
    public var isUnderWay: Bool { my.incoming != nil || my.reading != nil || my.taking != nil }

    /// There may be something to say or to do later, also when nothing happens.
    public var isBusy: Bool {
        if mine.map({ !$0.isOver }) ?? false || isUnderWay { return true }
        // Until the other one has heard how it ended, but not forever: its file or the next start says it too.
        return (mine != nil || dropped != nil) && hasHeard && isUnheard && said.times < 20
    }
    /// Somebody waits for an answer, or for the hike to appear.
    public var isInAHurry: Bool { my.order != nil || isUnderWay || isWatchedThere }
    private var isUnheard: Bool { theirs?.heard != .init(run: run, state: state) }

    /// Something the other one has to answer, whatever it has said before.
    /// - Returns: For `isAnswered`.
    public mutating func ask() -> Int {
        changed()
        return state
    }

    /// The last word of the other one was said after it had heard that question. One that was on its way before doesn't count.
    public func isAnswered(_ question: Int) -> Bool {
        theirs?.heard.map { $0.run == run && $0.state >= question } ?? false
    }

    /// By its last word, the other one has a hike that isn't over.
    public var hasHikeThere: Bool { theirs?.hike.map { !$0.outline.isOver } ?? false }

    /// What there is can't wait.
    public mutating func hurry() { isDue = true }

    /// Whether the other one has given the same warning on the same hike.
    /// - Parameter margin: How far apart both can say that it was, s.
    public func hasTold(_ what: String, at time: Double, within margin: Double) -> Bool {
        toldThere.contains { $0.what == what && abs($0.at - time) <= margin }
    }

    /// What the other one has told of the same hike.
    public var toldThere: [HikeWord.Told] {
        guard let theirs, let mine, theirs.hike?.outline.id == mine.recording.id else { return [] }
        return theirs.told
    }

    // MARK: What happens here

    /// A hike has started here, or is open again.
    public mutating func begin(_ copy: HikeCopy, papers: [HikePaper], at now: Double) {
        if isMine(copy.recording.id) {
            (my.copy, my.isOpen, my.papers) = (copy, true, papers)
            return changed()
        }
        turn(to: copy.recording.id)
        (my.copy, my.isOpen, my.papers, my.openedAt) = (copy, true, papers, now)
        if dropped?.id == copy.recording.id { dropped = nil }
        (isLost, askedAt, heardAt, elsewhere) = (false, nil, nil, nil)
        changed()
    }

    /// Only once it is on the disk. The other one never has more than that.
    public mutating func add(_ line: RawFormat.GPSLine, to hike: UUID) {
        if isMine(hike) { my.copy?.lines.append(line) }
    }

    /// A break has begun or ended, the hike has got its name, or is over. An end is only said once it is on the disk.
    public mutating func update(_ recording: HikeRecording) {
        guard let old = mine?.recording, old.id == recording.id else { return }
        my.copy?.recording = recording
        if old.pauses != recording.pauses { my.actedAt = recording.pauses?.last.map { $0.to ?? $0.from } ?? my.actedAt }
        if recording.endedAt != nil {
            (my.isOpen, my.order, my.asksAboutEnd, my.isUnsettled) = (false, nil, false, false)
            (my.heart, my.hasHeart) = (nil, false)
        }
        if old != recording { changed() }
    }

    public mutating func add(_ paper: HikePaper, to hike: UUID) {
        guard isMine(hike) else { return }
        my.papers.removeAll { $0.tag.kind == paper.tag.kind }
        my.papers.append(paper)
        changed()
    }

    /// The hiker didn't want to keep it.
    public mutating func drop(_ hike: UUID, at now: Double) {
        guard isMine(hike), var outline = mine?.outline else { return }
        outline.over = .init(at: now, distance: 0, isDropped: true)
        turn(to: nil)
        dropped = outline
        changed()
    }

    /// The hiker has done something while the other one records.
    public mutating func say(_ kind: HikeWord.Order.Kind, of hike: UUID, at now: Double) -> [Step] {
        guard isMine(hike) else { return [] }
        if isLost, my.taking == nil { return takeOver(at: now) + [.act(kind, hike)] }
        (my.order, my.orderedAt) = (.init(hike: hike, kind: kind, at: now), now)
        changed()
        return []
    }

    public mutating func lead(_ way: HikeWord.Way, of hike: UUID) {
        guard isMine(hike) else { return }
        my.way = way
        changed()
    }

    /// The hiker has got this warning. On the watch never before they have, as the iPhone is quiet then. The iPhone, whose word keeps no
    /// warning back, says it once it is going to warn.
    public mutating func tell(_ what: String, at time: Double, of hike: UUID) {
        guard isMine(hike) else { return }
        my.told = (my.told + [.init(what: what, at: time)]).suffix(8)
        changed()
    }

    /// Newer trails than those the hike began with list this as closed on its way. The newest ones count, wherever they are.
    public mutating func know(_ closures: LaterClosures, of hike: UUID) {
        guard isMine(hike), mine?.isOver == false, closures.adds(to: my.closures), let packed = try? closures.packed()
        else { return }
        (my.closures, my.saysClosures) = (closures, (closures, packed))
        if packed.count > Self.mostClosures {
            let place = mine?.lines.last?.fix.coordinate
            let short = try? closures.shortened(to: Self.mostClosures, near: place)
            my.saysClosures = short.flatMap { short in (try? short.packed()).map { (short, $0) } }
        }
        changed()
    }

    /// The other side doesn't know of these closures yet, and can read them.
    private var untoldClosures: Data? {
        guard let mine, let (closures, packed) = my.saysClosures, let theirs,
            theirs.hike?.outline.id == mine.recording.id, let known = theirs.knows,
            closures.adds(to: known, isPart: theirs.knowsPart ?? false)
        else { return nil }
        return packed
    }

    private mutating func learn(from word: HikeWord) -> [Step] {
        guard let packed = word.closures, let mine, !mine.isOver, word.hike?.outline.id == mine.recording.id,
            let closures = try? LaterClosures(packed: packed), closures.adds(to: my.closures)
        else { return [] }
        know(closures, of: mine.recording.id)
        return [.learn(closures, mine.recording.id)]
    }

    /// The heart rate during the hike under way, as the watch has last measured it. It can be an old one: see `isCurrent`. Nil until the
    /// first of this hike, and on the iPhone while nobody looks at the hike.
    public var heart: HeartRate? { my.heart }
    /// There was one during this hike, so there is a place for it on the screen.
    public var hasHeart: Bool { my.hasHeart }

    /// The watch has measured it.
    /// - Parameter hike: The one that was measured. For any other, and for one that is over, it doesn't count.
    public mutating func measure(_ heart: HeartRate, of hike: UUID) {
        if side == .watch, isMine(hike), mine?.isOver == false { (my.heart, my.hasHeart) = (heart, true) }
    }

    /// The other device can't be reached any more, or can be again. What was going on there may have changed meanwhile.
    public mutating func contactChanged() { lookedAt = nil }

    /// The hiker goes on, whatever was said on the other device.
    public mutating func keep(_ hike: UUID) {
        guard isMine(hike) else { return }
        (my.isKept, my.asksAboutEnd) = (true, false)
        changed()
    }

    private mutating func takeOver(at now: Double) -> [Step] {
        guard isFollowing, my.taking == nil else { return [] }
        let (side, count) = (side, mine?.lines.count ?? 0)
        my.copy?.recording.beginStretch(by: side, after: count)
        (my.order, my.incoming) = (nil, nil)
        changed()
        return mine.map { [.takeOver($0.recording)] } ?? []
    }

    /// After having asked whether the hike goes on.
    public mutating func takeOverNow(at now: Double) -> [Step] { takeOver(at: now) }

    /// - Parameter mayLocate: The app can use GPS from here on. In the background iOS doesn't let it begin.
    public mutating func tick(at now: Double, mayLocate: Bool) -> [Step] {
        let hasSlept = tickedAt.map { now - $0 > Times.asleepAfter } ?? false
        tickedAt = now
        guard isFollowing, my.isOpen, my.taking == nil, let mine else { return [] }
        if hasSlept, my.order != nil || askedAt != nil {
            // The answer may be on its way in this moment.
            (my.orderedAt, askedAt, isDue) = (now, askedAt.map { _ in now }, true)
        }
        if let order = my.order, now - my.orderedAt >= Times.orderIn {
            // The hiker is right here, so this one does it.
            isLost = true
            return takeOver(at: now) + [.act(order.kind, order.hike)]
        }
        let last = heardAt ?? my.openedAt
        if now - last >= Times.askAfter, askedAt == nil { (askedAt, isDue) = (now, true) }
        if !isLost, now - last >= Times.lostAfter, let askedAt, now - askedAt >= Times.answerIn { isLost = true }
        guard isLost, mayLocate, !mine.recording.isPaused, !my.hasAskedIfStillHiking else { return [] }
        let known = max(heardAt ?? 0, mine.lines.last?.ts ?? mine.recording.startedAt)
        if now - known > Times.goesOnFor {
            my.hasAskedIfStillHiking = true
            return [.askIfStillHiking(mine.recording.id)]
        }
        return takeOver(at: now)
    }

    // MARK: On the disk

    /// The hike of the last `follow` is on the disk here, as the other one has it. Only from now on this one says so.
    public mutating func hasTaken(_ hike: UUID, at now: Double) {
        guard let copy = my.taking, copy.recording.id == hike else { return }
        (my.copy, my.taking, my.incoming) = (copy, nil, nil)
        (my.beats, my.losesTo, my.isKept, my.asksAboutEnd) = (nil, nil, false, false)
        (my.isOpen, my.openedAt, my.hasAskedIfStillHiking, my.isUnsettled) = (!copy.isOver, now, false, false)
        if copy.isOver { (my.order, my.heart, my.hasHeart) = (nil, nil, false) }
        if dropped?.id == hike { dropped = nil }
        // Whatever was said meanwhile has to be said again.
        (isLost, askedAt) = (false, copy.isOver ? nil : now)
        changed()
    }

    /// It isn't, such as on a full device. Then all is as it was, and it is tried again later.
    /// - Returns: What the hiker did meanwhile, for this device to do.
    public mutating func couldNotTake(_ hike: UUID, at now: Double) -> [Step] {
        guard my.taking?.recording.id == hike else { return [] }
        (my.taking, my.isUnsettled, my.triesAgainAt) = (nil, true, now + Times.triesAgainAfter)
        guard isRecording, let order = my.order else { return [] }
        my.order = nil
        return [.act(order.kind, order.hike)]
    }

    // MARK: Hearing

    /// - Parameters:
    ///   - isLate: It came before the contact was lost or came back, and was only read now. Whoever looked at the hike there can have put
    ///     it away since.
    ///   - known: What is saved here of a hike that isn't open.
    public mutating func hear(
        _ word: HikeWord, at now: Double, isLate: Bool = false, known: (UUID) -> Known? = { _ in nil }
    ) -> [Step] {
        guard word.from == side.other else { return [] }
        if let theirs {
            // An old one, or one that came twice.
            guard word.run == theirs.run ? word.number > theirs.number : word.sentAt >= theirs.sentAt else { return [] }
        }
        let before = theirs
        theirs = word
        theirs?.fixes = nil
        theirs?.piece = nil
        theirs?.heart = nil
        theirs?.closures = nil
        lookedAt = word.isWatched && !isLate ? now : nil
        // It can have been on its way when the hike was put away here.
        if side == .phone, isWatched, let heart = word.heart, let mine, !mine.isOver,
            word.hike?.outline.id == mine.recording.id
        {
            (my.heart, my.hasHeart) = (heart, true)
        }
        // Somebody who doesn't know this hike isn't recording it.
        if !isFollowing || word.hike?.outline.id == mine?.recording.id {
            (heardAt, askedAt, isLost, my.hasAskedIfStillHiking) = (now, nil, false, false)
        }
        if word.asks || before?.run != word.run || before?.state != word.state { isDue = true }
        // It says all of this again, as it isn't told that it was heard.
        if my.taking != nil { return [] }
        my.isUnsettled = false

        if let took = word.took, took == my.order?.id { my.order = nil }
        var steps = open(word, known: known)
        steps += meet(word, at: now, known: known)
        if let order = word.order, order.id != my.took { steps += take(order, at: now) }
        if let new = word.way, new.at > my.way?.at ?? -.infinity, let id = mine?.recording.id,
            word.hike?.outline.id == id
        {
            my.way = new
            steps.append(.lead(new, id))
        }
        steps += learn(from: word)
        if untoldClosures != nil { isDue = true }
        // There is more to get than what has just come by itself.
        if let have = word.have, let mine, have.end == mine.outline.end, have.fixes < min(said.fixes, mine.lines.count)
        {
            isDue = true
        }
        if let want = word.wants, my.papers.contains(where: { $0.tag.hash == want.hash }) { isDue = true }
        return steps
    }

    /// The file of a hike that has ended on the watch, while it still goes on here. It says the same as a word, with all fixes.
    public mutating func hear(_ parcel: HikeParcel, at now: Double) -> [Step] {
        guard let mine, mine.recording.id == parcel.recording.id, side == .phone else { return [] }
        let copy = HikeCopy(parcel.recording, lines: HikeWord.unpack(parcel.gps) ?? [])
        let (me, them) = (mine.outline, copy.outline)
        var word = HikeWord(from: .watch, run: UUID())
        (word.number, word.sentAt, word.state) = (1, now, 1)
        word.hike = .init(outline: them, name: copy.recording.hikeName)
        word.fixes = .init(end: them.end, from: 0, gps: parcel.gps)
        word.walked = .init(against: me.end, distance: copy.walked(after: them.common(with: me).fixes))
        word.hasWorkout = parcel.recording.healthWorkout != nil
        return hear(word, at: now)
    }

    /// Only for the hike it was said of. Said of another one it isn't answered, and then it is done there.
    private mutating func take(_ order: HikeWord.Order, at now: Double) -> [Step] {
        guard isMine(order.hike), isRecording, my.isOpen else { return [] }
        my.took = order.id
        changed()
        // Whoever said it has long done it there, or something else was said here since.
        guard now - order.at <= 3 * Times.orderIn, order.at >= my.actedAt else { return [] }
        my.actedAt = order.at
        return [.act(order.kind, order.hike)]
    }

    /// Whatever of `word` belongs to the hike that is open here, or to the one that is there.
    private mutating func open(_ word: HikeWord, known: (UUID) -> Known?) -> [Step] {
        let steps = turn(to: word, known: known)
        // Along with the first word, unasked.
        if mine == nil, my.id != nil, my.papers.isEmpty, my.reading == nil, let piece = word.piece, piece.from == 0,
            !unreadable.contains(piece.hash),
            let tag = word.offers.first(where: { $0.hash == piece.hash && $0.kind == .hike })
        {
            my.reading = (tag, Data())
        }
        return steps + read(word)
    }

    /// While none is under way here, this one is all about the hike that is under way there. The last one that was here is saved, and
    /// nothing of it goes into the next.
    private mutating func turn(to word: HikeWord, known: (UUID) -> Known?) -> [Step] {
        guard mine?.isOver ?? true else { return [] }
        guard let subject = word.hike, !subject.outline.isOver else {
            // What was being fetched is over. Its file brings it.
            if mine == nil { turn(to: nil) }
            return []
        }
        let them = subject.outline
        if my.id == them.id { return [] }
        switch known(them.id) {
        case .dropped(let outline) where !subject.isKept:
            // The other one hears of it, and says whether the hiker has walked on.
            turn(to: nil)
            if dropped?.id != outline.id {
                dropped = outline
                changed()
            }
        case .copy(let copy, let paper):
            turn(to: them.id)
            (my.copy, my.papers) = (copy, paper.map { [$0] } ?? [])
            changed()
            if !copy.isOver, copy.recording.writer == side, them.writer == side.other,
                copy.outline.relation(to: them) != .behind
            {
                // It was cut off here, and the other one goes on with it. Then so does this one, and they find out.
                return [.resume(copy.recording)]
            }
        default: turn(to: them.id)
        }
        return []
    }

    private mutating func meet(_ word: HikeWord, at now: Double, known: (UUID) -> Known?) -> [Step] {
        if let gone = word.dropped, let mine, isMine(gone.id), !mine.isOver, word.hike?.outline.id != gone.id,
            !my.isKept, !my.asksAboutEnd
        {
            return hearOfEnd(gone, word, at: now)
        }
        elsewhere = nil
        guard let subject = word.hike else { return [] }
        let them = subject.outline
        if let mine, !mine.isOver, !isMine(them.id) { return meetAnother(subject, word, at: now, known: known) }
        guard my.id == them.id else { return [] }
        if mine == nil { return collect(subject, word, at: now) }
        guard let me = mine?.outline else { return [] }
        if me.isOver, !them.isOver {
            // The other one finds out what that means for it.
            if my.apartFrom != them.end, me.relation(to: them) == .apart {
                my.apartFrom = them.end
                changed()
            }
            return subject.isKept ? collect(subject, word, at: now) : []
        }
        switch me.relation(to: them) {
        case .same:
            my.incoming = nil
            guard isFollowing, let mine else { return [] }
            return my.isOpen ? [.append([], mine.recording, word.live)] : collect(subject, word, at: now)
        case .ahead: return []
        case .behind: return me.writer == side || !my.isOpen ? collect(subject, word, at: now) : goAlong(subject, word)
        case .apart:
            if my.apartFrom != them.end {
                my.apartFrom = them.end
                changed()
            }
            // Who only follows has nothing of their own.
            if me.writer == side.other { return collect(subject, word, at: now) }
            if them.writer == side { return [] }
            return switch (me.isOver, them.isOver) {
            case (false, false): decide(subject, word, at: now)
            case (false, true): hearOfEnd(them, word, at: now)
            case (true, _): []
            }
        }
    }

    /// More of the same. It is added right away, also while not all of it is here. That it is over only counts once it is saved.
    private mutating func goAlong(_ subject: HikeWord.Subject, _ word: HikeWord) -> [Step] {
        guard var copy = mine else { return [] }
        let new = Self.lines(in: word, of: subject.outline.end, from: copy.lines.count)
        copy.lines += new
        let isAll = copy.lines.count >= subject.outline.fixes
        let last = copy.lines.last?.ts ?? subject.outline.startedAt
        copy.recording.take(subject.outline, until: isAll ? nil : last)
        copy.recording.hikeName = subject.name
        if !new.isEmpty || !isAll { isDue = true }
        let recording = copy.recording
        if copy.isOver {
            copy.recording = recording.goingOn(with: mine?.recording.pace)
            my.isUnsettled = true
        }
        my.copy = copy
        return [.append(new, recording, isAll ? word.live : nil)]
    }

    private static func lines(in word: HikeWord, of end: UUID, from: Int) -> [RawFormat.GPSLine] {
        guard let fixes = word.fixes, fixes.end == end, fixes.from <= from, let lines = HikeWord.unpack(fixes.gps)
        else {
            return []
        }
        return Array(lines.dropFirst(from - fixes.from))
    }

    /// Takes the hike as the other one has it, once all of it is here.
    private mutating func collect(_ subject: HikeWord.Subject, _ word: HikeWord, at now: Double) -> [Step] {
        let them = subject.outline
        let from = mine?.outline.common(with: them).fixes ?? 0
        if my.incoming?.end != them.end || my.incoming?.from != from {
            (my.incoming, isDue) = ((them.end, from, []), true)
        }
        let new = Self.lines(in: word, of: them.end, from: from + (my.incoming?.lines.count ?? 0))
        my.incoming?.lines += new
        guard let lines = my.incoming?.lines, from + lines.count >= them.fixes else {
            isDue = isDue || !new.isEmpty
            return []
        }
        let paper = my.papers.first { $0.tag.kind == .hike }
        if paper == nil, !my.isOpen, !them.isOver { return [] }
        var handed: HandedHike?
        if !my.isOpen, !them.isOver, let paper {
            handed = try? paper.value()
            guard handed?.recording.id == them.id else {
                // Such as from a newer app. Then each goes by itself, as before.
                unreadable.insert(paper.tag.hash)
                my.papers = []
                return []
            }
        }
        guard var copy = mine ?? handed.map({ HikeCopy($0.recording, lines: []) }) else { return [] }
        copy.lines = Array(copy.lines.prefix(from)) + lines
        copy.recording.take(them)
        copy.recording.hikeName = subject.name
        guard now >= my.triesAgainAt else {
            my.isUnsettled = true
            return []
        }
        my.taking = copy
        return [.follow(copy, handed)]
    }

    /// Both have gone on. Only the iPhone decides, or both could for a moment think that they have won, or lost.
    private mutating func decide(_ subject: HikeWord.Subject, _ word: HikeWord, at now: Double) -> [Step] {
        guard let mine else { return [] }
        let (me, them) = (mine.outline, subject.outline)
        if side == .watch { return word.beats == me.end ? collect(subject, word, at: now) : [] }
        if my.losesTo == them.end { return collect(subject, word, at: now) }
        if my.beats == them.end { return [] }
        guard let walked = word.walked, walked.against == me.end else { return [] }
        if wins(over: them, walked: walked.distance) {
            my.beats = them.end
            changed()
            return []
        }
        my.losesTo = them.end
        return collect(subject, word, at: now)
    }

    private func wins(over them: HikeOutline, walked: Double) -> Bool {
        guard let mine else { return false }
        let me = mine.outline
        return HikeBranch(me, and: them, walked: mine.walked(after: me.common(with: them).fixes), side: side).wins(
            over: HikeBranch(them, and: me, walked: walked, side: side.other))
    }

    /// The hike is over there, and goes on here. Never without asking when the hiker has walked on.
    private mutating func hearOfEnd(_ them: HikeOutline, _ word: HikeWord, at now: Double) -> [Step] {
        guard let mine, let over = them.over, !my.isKept, !my.asksAboutEnd else { return [] }
        let me = mine.outline
        if me.writer == side {
            // Who drops a hike has seen next to nothing of it.
            let since =
                over.isDropped ? mine.walked(after: me.common(with: them).fixes) : mine.walked(after: over.at)
            if since >= HikeBranch.hikesOn {
                my.asksAboutEnd = true
                return [.ask(LateEnd(hike: me.id, at: over.at, isDropped: over.isDropped))]
            }
        }
        if over.isDropped {
            turn(to: nil)
            dropped = them
            changed()
            return [.drop(me.id)]
        }
        // They only ended it, as this one didn't answer. All that was recorded until then is here.
        if them.fixes == me.common(with: them).fixes {
            my.isUnsettled = true
            return [.end(at: over.at, isGuess: over.isGuess ?? false, me.id)]
        }
        guard let subject = word.hike, let walked = word.walked, walked.against == me.end else { return [] }
        if my.losesTo != them.end, wins(over: them, walked: walked.distance) {
            my.isUnsettled = true
            return [.end(at: over.at, isGuess: over.isGuess ?? false, me.id)]
        }
        my.losesTo = them.end
        return collect(subject, word, at: now)
    }

    /// Two hikes are never mixed.
    private mutating func meetAnother(
        _ subject: HikeWord.Subject, _ word: HikeWord, at now: Double, known: (UUID) -> Known?
    ) -> [Step] {
        let them = subject.outline
        // Of an old one, or of one that the other has from here and will hear about.
        guard let mine, !them.isOver, them.writer != side else { return [] }
        let id = mine.recording.id
        var steps: [Step]
        if mine.recording.writer == side.other {
            if my.order?.kind == .drop {
                // Said here a moment ago, and nobody there has that hike any more.
                drop(id, at: now)
                steps = [.drop(id)]
            } else {
                turn(to: nil)
                steps = [.close(id)]
            }
        } else {
            let isLater = (mine.recording.startedAt, side.rawValue) > (them.startedAt, side.other.rawValue)
            guard mine.isTiny(at: now), !subject.isTiny || isLater else {
                elsewhere = subject.name
                return []
            }
            drop(id, at: now)
            steps = [.giveWay(id)]
        }
        (heardAt, askedAt, isLost) = (now, nil, false)
        steps += open(word, known: known)
        return steps + meet(word, at: now, known: known)
    }

    // MARK: Papers

    /// What is still to be read: first the hike itself, and then what is around it.
    private var wantedPaper: HikePaper.Tag? {
        guard let theirs, let id = my.id, theirs.hike?.outline.id == id, my.incoming != nil || isFollowing else {
            return nil
        }
        func has(_ kind: HikePaper.Kind) -> HikePaper? { my.papers.first { $0.tag.kind == kind } }
        return theirs.offers.first { $0.kind == .hike && has(.hike) == nil && !unreadable.contains($0.hash) }
            ?? theirs.offers.first {
                $0.kind == .around && has(.around)?.tag != $0 && !unreadable.contains($0.hash)
            }
    }

    private mutating func read(_ word: HikeWord) -> [Step] {
        guard let piece = word.piece, let tag = my.reading?.tag, piece.hash == tag.hash,
            piece.from == my.reading?.data.count
        else { return [] }
        my.reading?.data.append(piece.data)
        isDue = true
        guard let data = my.reading?.data, data.count >= tag.size else { return [] }
        my.reading = nil
        let paper = HikePaper(tag.kind, data: data)
        guard paper.tag == tag else { return [] }
        my.papers.removeAll { $0.tag.kind == tag.kind }
        my.papers.append(paper)
        guard tag.kind == .around else { return [] }
        guard let around: Surroundings = try? paper.value() else {
            unreadable.insert(tag.hash)
            return []
        }
        return my.id.map { [.around(around, $0)] } ?? []
    }

    // MARK: Speaking

    /// The next word. Nil while there is nothing to say.
    /// - Parameter isAsking: Something has to come back, as when the app has just been opened.
    public mutating func speak(at now: Double, isAsking: Bool = false) -> HikeWord? {
        guard isDue || isAsking || hasToSay(at: now) else { return nil }
        let isNews = theirs.map { $0.heard != .init(run: run, state: state) } ?? true
        (number, isDue) = (number + 1, false)
        said = (now, mine?.lines.count ?? 0, isNews ? said.times + 1 : 0)

        var word = HikeWord(from: side, run: run)
        (word.number, word.sentAt, word.state) = (number, now, state)
        if my.taking == nil, !my.isUnsettled { word.heard = theirs.map { .init(run: $0.run, state: $0.state) } }
        word.asks = isAsking || askedAt != nil
        word.dropped = dropped
        (word.order, word.took, word.way, word.beats) = (my.order, my.took, my.way, my.beats)
        (word.isWatched, word.hasWorkout, word.told) = (isWatched, hasWorkout, my.told)
        if let mine {
            word.hike = .init(
                outline: mine.outline, name: mine.recording.hikeName, isKept: my.isKept,
                isTiny: !mine.isOver && mine.isTiny(at: now))
            if isRecording { word.live = live }
            word.offers = my.papers.map(\.tag)
            if let heart = heartToSay(at: now) { (word.heart, saidHeart) = (heart, heart) }
            word.knows = my.closures?.edition ?? 0
            if my.closures?.isPart == true { word.knowsPart = true }
        }
        speakOfTheirs(&word)
        // A piece of a paper leaves no room for them.
        if word.piece == nil { word.closures = untoldClosures }
        if isRecording, word.piece == nil, theirs?.wants == nil, theirs?.hike?.outline.id != mine?.recording.id,
            let paper = my.papers.first(where: { $0.tag.kind == .hike }), paper.data.count <= Self.unasked
        {
            word.piece = .init(hash: paper.tag.hash, from: 0, data: paper.data)
        }
        return word
    }

    /// What depends on what the other one has.
    private mutating func speakOfTheirs(_ word: inout HikeWord) {
        guard let theirs else { return }
        if let tag = wantedPaper {
            if my.reading?.tag != tag { my.reading = (tag, Data()) }
            word.wants = .init(hash: tag.hash, from: my.reading?.data.count ?? 0)
        }
        if let want = theirs.wants, let paper = my.papers.first(where: { $0.tag.hash == want.hash }),
            want.from < paper.data.count
        {
            word.piece = .init(
                hash: want.hash, from: want.from, data: paper.data.dropFirst(want.from).prefix(Self.most.bytes))
        }
        let them = theirs.hike?.outline
        if let incoming = my.incoming, incoming.end == them?.end {
            word.have = .init(end: incoming.end, fixes: incoming.from + incoming.lines.count)
        } else if let them, let mine, mine.recording.id == them.id, mine.outline.relation(to: them) != .apart {
            word.have = .init(end: them.end, fixes: min(mine.lines.count, them.fixes))
        }
        guard let mine else { return }
        let me = mine.outline
        if let them, them.id == me.id, me.relation(to: them) == .apart {
            word.walked = .init(against: them.end, distance: mine.walked(after: me.common(with: them).fixes))
        }
        if let have = theirs.have, have.end == me.end, have.fixes < me.fixes {
            let most = word.piece == nil ? Self.most.fixes : Self.most.alongPaper
            if let gps = try? HikeWord.pack(mine.lines.dropFirst(have.fixes).prefix(most)) {
                word.fixes = .init(end: me.end, from: have.fixes, gps: gps)
            }
        }
    }

    /// Never sent for nothing: only from the watch, to an iPhone that shows this hike right now, and no old one. That it shows it has to
    /// be from a word since the last contact, and not long ago.
    private func heartToSay(at now: Double) -> HeartRate? {
        guard side == .watch, let heart = my.heart, heart.isCurrent(at: now), let mine, !mine.isOver,
            let lookedAt, abs(now - lookedAt) <= Times.looked, theirs?.hike?.outline.id == mine.recording.id
        else { return nil }
        return heart
    }

    private func hasToSay(at now: Double) -> Bool {
        let since = now - said.at
        // Nobody is there yet to hear of nothing.
        let hasNews = mine != nil || dropped != nil || theirs != nil
        // Still to come: a part of the hike, or a paper.
        if isUnheard && hasNews || my.incoming != nil || my.reading != nil || my.order != nil,
            since >= Times.again[min(max(said.times, 1), Times.again.count) - 1]
        {
            return true
        }
        if askedAt != nil, since >= Times.answerIn { return true }
        if since >= Times.heart, let heart = heartToSay(at: now), heart != saidHeart { return true }
        // Else the watch would stop sending the heart rate.
        if side == .phone, isWatched, since >= Times.looks, let mine, !mine.isOver,
            theirs?.hike?.outline.id == mine.recording.id
        {
            return true
        }
        guard isRecording else { return false }
        let isEager = theirs?.isWatched ?? false && (mine?.lines.count ?? 0) > said.fixes
        return since >= (isEager ? Times.whenWatched : Times.whenNot)
    }
}
