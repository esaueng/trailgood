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
    }

    /// How many fixes go at once, and how many bytes of a paper. WatchConnectivity takes some 65 KB.
    static let most = (fixes: 600, alongPaper: 100, bytes: 40_000)
    /// A hike of no more bytes than this goes along unasked, so that it is on the other device at once.
    static let unasked = 16_000

    /// The hike was ended on the other device, and the hiker has walked on since.
    public struct LateEnd: Sendable, Hashable {
        public var at: Double
        public var isDropped: Bool
    }

    public enum Step: Sendable {
        /// Show this hike and follow it, in place of what there is of it here. One that has ended is saved.
        case follow(HikeCopy, HandedHike?)
        /// The other one has recorded this. The hike can have ended with it.
        case append([RawFormat.GPSLine], HikeRecording, HikeWord.Live?)
        /// From here on this device records.
        case takeOver(HikeRecording)
        /// The hiker did this, there, or here while there was no answer.
        case act(HikeWord.Order.Kind)
        case lead(HikeWord.Way)
        /// The hike ended there at this time, and hasn't gone on here since.
        case end(at: Double)
        /// The hiker doesn't want to keep it.
        case drop
        case ask(LateEnd)
        /// There has been no contact for so long that nobody knows whether the hike goes on.
        case askIfStillHiking
        /// The hike here has only just begun, and the other device has one already. That is shown instead.
        case giveWay
        /// The other device has begun another hike, so what there is of this one is all that comes.
        case close
        /// It goes on here.
        case resume(HikeRecording)
        case around(Surroundings)
    }

    /// What is saved here of a hike that isn't open.
    public enum Known: Sendable {
        case copy(HikeCopy, HikePaper?)
        case dropped(HikeOutline)
    }

    public let side: HikeSide

    /// The hike here. It stays for a while after it has ended, for the other one to hear of that.
    public private(set) var mine: HikeCopy?
    /// Somebody has it on a screen here.
    private var isOpen = false
    private var dropped: HikeOutline?
    private var isKept = false
    /// The hiker is being asked.
    private var asksAboutEnd = false
    private var papers: [HikePaper] = []

    /// The last thing that was heard, and when.
    private var theirs: HikeWord?
    private var heardAt: Double?
    /// When the hike was opened here.
    private var openedAt = 0.0
    private var askedAt: Double?
    private var tickedAt: Double?
    private var hasAskedIfStillHiking = false
    /// Nothing was heard for so long that this side goes by itself.
    public private(set) var isLost = false

    private let run = UUID()
    private var number = 0
    private var state = 1
    private var isDue = false
    private var said = (at: -Double.infinity, fixes: 0, times: 0)

    /// The way on of the other one, until all of it is here.
    private var incoming: (end: UUID, from: Int, lines: [RawFormat.GPSLine])?
    private var reading: (tag: HikePaper.Tag, data: Data)?
    /// Papers that can't be read here, such as those of a newer app.
    private var unreadable: Set<String> = []
    private var beats: UUID?
    private var losesTo: UUID?
    /// The branch of the other one that this one has gone apart from. It has to hear how far the hiker went here.
    private var apartFrom: UUID?

    private var order: HikeWord.Order?
    /// Since then the other one can answer that.
    private var orderedAt = 0.0
    private var took: UUID?
    private var actedAt = -Double.infinity
    private var way: HikeWord.Way?

    /// The other device has a hike under way that isn't this one.
    public private(set) var elsewhere: String?

    /// Somebody looks at the hike here.
    public var isWatched = false { didSet { if isWatched != oldValue { changed() } } }
    /// Apple Health gets the hike from here.
    public var hasWorkout = false { didSet { if hasWorkout != oldValue { changed() } } }
    public var live: HikeWord.Live? {
        didSet {
            // Only what is wrong can't wait. The rest goes along.
            if oldValue?.isBlind != live?.isBlind || oldValue?.isNotSaving != live?.isNotSaving { changed() }
        }
    }
    /// The last warnings that the hiker has got here.
    private var told: [HikeWord.Told] = []

    public init(side: HikeSide) { self.side = side }

    private mutating func changed() { (state, isDue, said.times) = (state + 1, true, 0) }

    // MARK: What there is

    /// The hike goes on, and the other one records it.
    public var isFollowing: Bool {
        mine.map { $0.recording.endedAt == nil && $0.recording.writer == side.other } ?? false
    }
    private var isRecording: Bool { mine.map { $0.recording.endedAt == nil && $0.recording.writer == side } ?? false }
    /// Since when nothing was heard, once that is so long that it matters.
    public var lostSince: Double? { isLost ? heardAt ?? openedAt : nil }
    /// Something the hiker did is on its way.
    public var isWaiting: Bool { order != nil }
    public var hasHeard: Bool { heardAt != nil }
    /// By the last word, Apple Health gets the hike from the other device.
    public var otherHasWorkout: Bool { theirs?.hasWorkout ?? false }

    /// There may be something to say or to do later, also when nothing happens.
    public var isBusy: Bool {
        if mine.map({ $0.recording.endedAt == nil }) ?? false || incoming != nil || reading != nil { return true }
        // Until the other one has heard how it ended, but not forever: its file or the next start says it too.
        return (mine != nil || dropped != nil) && hasHeard && isUnheard && said.times < 20
    }
    /// Somebody waits for an answer, or for the hike to appear.
    public var isInAHurry: Bool { order != nil || incoming != nil || reading != nil || theirs?.isWatched ?? false }
    private var isUnheard: Bool { theirs?.heard != .init(run: run, state: state) }

    /// What there is can't wait.
    public mutating func hurry() { isDue = true }

    /// Whether the other one has given the same warning at about that time.
    public func hasTold(_ what: String, at time: Double) -> Bool {
        theirs?.told.contains { $0.what == what && abs($0.at - time) <= Times.sameWarning } ?? false
    }

    // MARK: What happens here

    /// A hike has started here, or is open again.
    public mutating func begin(_ copy: HikeCopy, papers: [HikePaper], at now: Double) {
        let isSame = copy.recording.id == mine?.recording.id
        (mine, isOpen, self.papers) = (copy, true, papers)
        if isSame { return changed() }
        (isKept, asksAboutEnd, isLost, askedAt, hasAskedIfStillHiking) = (false, false, false, nil, false)
        (incoming, reading, beats, losesTo, order, way, elsewhere) = (nil, nil, nil, nil, nil, nil, nil)
        (openedAt, heardAt) = (now, nil)
        changed()
    }

    /// Only once it is on the disk. The other one never has more than that.
    public mutating func add(_ line: RawFormat.GPSLine) { mine?.lines.append(line) }

    /// A break has begun or ended, the hike has got its name, or is over.
    public mutating func update(_ recording: HikeRecording) {
        guard let old = mine?.recording, old.id == recording.id else { return }
        mine?.recording = recording
        if old.pauses != recording.pauses { actedAt = recording.pauses?.last.map { $0.to ?? $0.from } ?? actedAt }
        if recording.endedAt != nil { (isOpen, order, asksAboutEnd) = (false, nil, false) }
        if old != recording { changed() }
    }

    public mutating func add(_ paper: HikePaper) {
        papers.removeAll { $0.tag.kind == paper.tag.kind }
        papers.append(paper)
        changed()
    }

    /// The hiker didn't want to keep it.
    public mutating func drop(at now: Double) {
        guard var outline = mine?.outline else { return }
        outline.over = .init(at: now, distance: 0, isDropped: true)
        forget()
        dropped = outline
    }

    /// It can't be shown here.
    public mutating func forget() {
        (mine, isOpen, papers, order, asksAboutEnd, incoming) = (nil, false, [], nil, false, nil)
        changed()
    }

    /// The hiker has done something while the other one records.
    public mutating func say(_ kind: HikeWord.Order.Kind, at now: Double) -> [Step] {
        if isLost { return takeOver(at: now) + [.act(kind)] }
        (order, orderedAt) = (.init(kind: kind, at: now), now)
        changed()
        return []
    }

    public mutating func lead(_ way: HikeWord.Way) {
        self.way = way
        changed()
    }

    public mutating func tell(_ what: String, at time: Double) {
        told = (told + [.init(what: what, at: time)]).suffix(8)
        changed()
    }

    /// The hiker goes on, whatever was said on the other device.
    public mutating func keep() {
        (isKept, asksAboutEnd) = (true, false)
        changed()
    }

    private mutating func takeOver(at now: Double) -> [Step] {
        guard isFollowing else { return [] }
        let (side, count) = (side, mine?.lines.count ?? 0)
        mine?.recording.beginStretch(by: side, after: count)
        (order, incoming) = (nil, nil)
        changed()
        return mine.map { [.takeOver($0.recording)] } ?? []
    }

    /// After having asked whether the hike goes on.
    public mutating func takeOverNow(at now: Double) -> [Step] { takeOver(at: now) }

    /// - Parameter mayLocate: The app can use GPS from here on. In the background iOS doesn't let it begin.
    public mutating func tick(at now: Double, mayLocate: Bool) -> [Step] {
        let hasSlept = tickedAt.map { now - $0 > Times.asleepAfter } ?? false
        tickedAt = now
        guard isFollowing, isOpen, let mine else { return [] }
        if hasSlept, order != nil || askedAt != nil {
            // The answer may be on its way in this moment.
            (orderedAt, askedAt, isDue) = (now, askedAt.map { _ in now }, true)
        }
        if let order, now - orderedAt >= Times.orderIn {
            // The hiker is right here, so this one does it.
            isLost = true
            return takeOver(at: now) + [.act(order.kind)]
        }
        let last = heardAt ?? openedAt
        if now - last >= Times.askAfter, askedAt == nil { (askedAt, isDue) = (now, true) }
        if !isLost, now - last >= Times.lostAfter, let askedAt, now - askedAt >= Times.answerIn { isLost = true }
        guard isLost, mayLocate, !mine.recording.isPaused, !hasAskedIfStillHiking else { return [] }
        let known = max(heardAt ?? 0, mine.lines.last?.ts ?? mine.recording.startedAt)
        if now - known > Times.goesOnFor {
            hasAskedIfStillHiking = true
            return [.askIfStillHiking]
        }
        return takeOver(at: now)
    }

    // MARK: Hearing

    /// - Parameter known: What is saved here of a hike that isn't open.
    public mutating func hear(_ word: HikeWord, at now: Double, known: (UUID) -> Known? = { _ in nil }) -> [Step] {
        guard word.from == side.other else { return [] }
        if let theirs {
            // An old one, or one that came twice.
            guard word.run == theirs.run ? word.number > theirs.number : word.sentAt >= theirs.sentAt else { return [] }
        }
        let before = theirs
        theirs = word
        theirs?.fixes = nil
        theirs?.piece = nil
        // Somebody who doesn't know this hike isn't recording it.
        if !isFollowing || word.hike?.outline.id == mine?.recording.id {
            (heardAt, askedAt, isLost, hasAskedIfStillHiking) = (now, nil, false, false)
        }
        if word.asks || before?.run != word.run || before?.state != word.state { isDue = true }

        var steps: [Step] = []
        if let took = word.took, took == order?.id { order = nil }
        let isUnasked = mine == nil && papers.isEmpty && reading == nil
        if isUnasked, let piece = word.piece, piece.from == 0, !unreadable.contains(piece.hash),
            let tag = word.offers.first(where: { $0.hash == piece.hash && $0.kind == .hike })
        {
            reading = (tag, Data())
        }
        steps += read(word)
        steps += meet(word, at: now, known: known)
        // It isn't one to show here.
        if isUnasked, mine == nil, incoming == nil { (papers, reading) = ([], nil) }
        if let order = word.order, order.id != took { steps += take(order, at: now) }
        if let new = word.way, new.at > way?.at ?? -.infinity, word.hike?.outline.id == mine?.recording.id {
            way = new
            steps.append(.lead(new))
        }
        // There is more to get than what has just come by itself.
        if let have = word.have, let mine, have.end == mine.outline.end, have.fixes < min(said.fixes, mine.lines.count)
        {
            isDue = true
        }
        if let want = word.wants, papers.contains(where: { $0.tag.hash == want.hash }) { isDue = true }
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

    private mutating func take(_ order: HikeWord.Order, at now: Double) -> [Step] {
        guard isRecording, isOpen else { return [] }
        took = order.id
        changed()
        // Whoever said it has long done it there, or something else was said here since.
        guard now - order.at <= 3 * Times.orderIn, order.at >= actedAt else { return [] }
        actedAt = order.at
        return [.act(order.kind)]
    }

    private mutating func meet(_ word: HikeWord, at now: Double, known: (UUID) -> Known?) -> [Step] {
        if let gone = word.dropped, gone.id == mine?.recording.id, mine?.recording.endedAt == nil {
            return hearOfEnd(gone, word)
        }
        guard let subject = word.hike else {
            elsewhere = nil
            return []
        }
        let them = subject.outline
        if let mine, mine.recording.id != them.id, mine.recording.endedAt == nil {
            return meetAnother(subject, word, at: now)
        }
        elsewhere = nil
        if mine?.recording.id != them.id {
            // Its file brings one that is over.
            if them.isOver { return [] }
            switch known(them.id) {
            case .dropped(let outline) where !subject.isKept:
                // The other one hears of it, and says whether the hiker has walked on.
                forget()
                dropped = outline
                return []
            case .copy(let copy, let paper):
                (mine, isOpen, papers, isKept) = (copy, false, paper.map { [$0] } ?? [], false)
                (incoming, beats, losesTo, way) = (nil, nil, nil, nil)
                changed()
                if copy.recording.endedAt == nil, copy.recording.writer == side, them.writer == side.other,
                    copy.outline.relation(to: them) != .behind
                {
                    // It was cut off here, and the other one goes on with it. Then so does this one, and they find out.
                    return [.resume(copy.recording)]
                }
            default: return collect(subject, word)
            }
        }
        guard let me = mine?.outline else { return [] }
        if me.isOver, !them.isOver {
            // The other one finds out what that means for it.
            if apartFrom != them.end, me.relation(to: them) == .apart {
                apartFrom = them.end
                changed()
            }
            return subject.isKept ? collect(subject, word) : []
        }
        switch me.relation(to: them) {
        case .same:
            incoming = nil
            guard isFollowing, let mine else { return [] }
            return isOpen ? [.append([], mine.recording, word.live)] : collect(subject, word)
        case .ahead: return []
        case .behind: return me.writer == side || !isOpen ? collect(subject, word) : goAlong(subject, word)
        case .apart:
            if apartFrom != them.end {
                apartFrom = them.end
                changed()
            }
            // Who only follows has nothing of their own.
            if me.writer == side.other { return collect(subject, word) }
            if them.writer == side { return [] }
            return switch (me.isOver, them.isOver) {
            case (false, false): decide(subject, word)
            case (false, true): hearOfEnd(them, word)
            case (true, _): []
            }
        }
    }

    /// More of the same. It is added right away, also while not all of it is here.
    private mutating func goAlong(_ subject: HikeWord.Subject, _ word: HikeWord) -> [Step] {
        guard let at = mine?.lines.count else { return [] }
        let new = Self.lines(in: word, of: subject.outline.end, from: at)
        mine?.lines += new
        let isAll = at + new.count >= subject.outline.fixes
        let last = mine?.lines.last?.ts ?? subject.outline.startedAt
        mine?.recording.take(subject.outline, until: isAll ? nil : last)
        mine?.recording.hikeName = subject.name
        if !new.isEmpty || !isAll { isDue = true }
        guard let recording = mine?.recording else { return [] }
        if recording.endedAt != nil {
            (isOpen, order) = (false, nil)
            changed()
        }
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
    private mutating func collect(_ subject: HikeWord.Subject, _ word: HikeWord) -> [Step] {
        let them = subject.outline
        let from = mine?.outline.common(with: them).fixes ?? 0
        if incoming?.end != them.end || incoming?.from != from { (incoming, isDue) = ((them.end, from, []), true) }
        let new = Self.lines(in: word, of: them.end, from: from + (incoming?.lines.count ?? 0))
        incoming?.lines += new
        guard let lines = incoming?.lines, from + lines.count >= them.fixes else {
            isDue = isDue || !new.isEmpty
            return []
        }
        let paper = papers.first { $0.tag.kind == .hike }
        if paper == nil, !isOpen, !them.isOver { return [] }
        var handed: HandedHike?
        if !isOpen, !them.isOver, let paper {
            handed = try? paper.value()
            guard handed?.recording.id == them.id else {
                // Such as from a newer app. Then each goes by itself, as before.
                unreadable.insert(paper.tag.hash)
                papers = []
                return []
            }
        }
        guard var copy = mine ?? handed.map({ HikeCopy($0.recording, lines: []) }) else { return [] }
        copy.lines = Array(copy.lines.prefix(from)) + lines
        copy.recording.take(them)
        copy.recording.hikeName = subject.name
        (mine, incoming, beats, losesTo, isKept, isLost, isOpen) = (copy, nil, nil, nil, false, false, !them.isOver)
        if them.isOver { order = nil }
        changed()
        return [.follow(copy, handed)]
    }

    /// Both have gone on. Only the iPhone decides, or both could for a moment think that they have won, or lost.
    private mutating func decide(_ subject: HikeWord.Subject, _ word: HikeWord) -> [Step] {
        guard let mine else { return [] }
        let (me, them) = (mine.outline, subject.outline)
        if side == .watch { return word.beats == me.end ? collect(subject, word) : [] }
        if losesTo == them.end { return collect(subject, word) }
        if beats == them.end { return [] }
        guard let walked = word.walked, walked.against == me.end else { return [] }
        if wins(over: them, walked: walked.distance) {
            beats = them.end
            changed()
            return []
        }
        losesTo = them.end
        return collect(subject, word)
    }

    private func wins(over them: HikeOutline, walked: Double) -> Bool {
        guard let mine else { return false }
        let me = mine.outline
        return HikeBranch(me, and: them, walked: mine.walked(after: me.common(with: them).fixes), side: side).wins(
            over: HikeBranch(them, and: me, walked: walked, side: side.other))
    }

    /// The hike is over there, and goes on here. Never without asking when the hiker has walked on.
    private mutating func hearOfEnd(_ them: HikeOutline, _ word: HikeWord) -> [Step] {
        guard let mine, let over = them.over, !isKept, !asksAboutEnd else { return [] }
        let me = mine.outline
        if me.writer == side {
            // Who drops a hike has seen next to nothing of it.
            let since =
                over.isDropped ? mine.walked(after: me.common(with: them).fixes) : mine.walked(after: over.at)
            if since >= HikeBranch.hikesOn {
                asksAboutEnd = true
                return [.ask(LateEnd(at: over.at, isDropped: over.isDropped))]
            }
        }
        if over.isDropped {
            forget()
            dropped = them
            return [.drop]
        }
        // They only ended it, as this one didn't answer. All that was recorded until then is here.
        if them.fixes == me.common(with: them).fixes { return [.end(at: over.at)] }
        guard let subject = word.hike, let walked = word.walked, walked.against == me.end else { return [] }
        if losesTo != them.end, wins(over: them, walked: walked.distance) { return [.end(at: over.at)] }
        losesTo = them.end
        return collect(subject, word)
    }

    /// Two hikes are never mixed.
    private mutating func meetAnother(_ subject: HikeWord.Subject, _ word: HikeWord, at now: Double) -> [Step] {
        let them = subject.outline
        // Of an old one, or of one that the other has from here and will hear about.
        guard let mine, !them.isOver, them.writer != side else { return [] }
        if mine.recording.writer == side.other {
            forget()
            return [.close] + collect(subject, word)
        }
        let isLater = (mine.recording.startedAt, side.rawValue) > (them.startedAt, side.other.rawValue)
        if mine.isTiny(at: now), !subject.isTiny || isLater {
            drop(at: now)
            return [.giveWay] + collect(subject, word)
        }
        elsewhere = subject.name
        return []
    }

    // MARK: Papers

    /// What is still to be read: first the hike itself, and then what is around it.
    private var wantedPaper: HikePaper.Tag? {
        guard let theirs, incoming != nil || isFollowing else { return nil }
        func has(_ kind: HikePaper.Kind) -> HikePaper? { papers.first { $0.tag.kind == kind } }
        return theirs.offers.first { $0.kind == .hike && has(.hike) == nil && !unreadable.contains($0.hash) }
            ?? theirs.offers.first {
                $0.kind == .around && has(.around)?.tag != $0 && !unreadable.contains($0.hash)
            }
    }

    private mutating func read(_ word: HikeWord) -> [Step] {
        guard let piece = word.piece, let tag = reading?.tag, piece.hash == tag.hash,
            piece.from == reading?.data.count
        else { return [] }
        reading?.data.append(piece.data)
        isDue = true
        guard let data = reading?.data, data.count >= tag.size else { return [] }
        reading = nil
        let paper = HikePaper(tag.kind, data: data)
        guard paper.tag == tag else { return [] }
        papers.removeAll { $0.tag.kind == tag.kind }
        papers.append(paper)
        guard tag.kind == .around else { return [] }
        guard let around: Surroundings = try? paper.value() else {
            unreadable.insert(tag.hash)
            return []
        }
        return [.around(around)]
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
        word.heard = theirs.map { .init(run: $0.run, state: $0.state) }
        word.asks = isAsking || askedAt != nil
        word.dropped = dropped
        (word.order, word.took, word.way, word.beats) = (order, took, way, beats)
        (word.isWatched, word.hasWorkout, word.told) = (isWatched, hasWorkout, told)
        if let mine {
            word.hike = .init(
                outline: mine.outline, name: mine.recording.hikeName, isKept: isKept,
                isTiny: mine.recording.endedAt == nil && mine.isTiny(at: now))
            if isRecording { word.live = live }
            word.offers = papers.map(\.tag)
        }
        speakOfTheirs(&word)
        if isRecording, word.piece == nil, theirs?.wants == nil, theirs?.hike?.outline.id != mine?.recording.id,
            let paper = papers.first(where: { $0.tag.kind == .hike }), paper.data.count <= Self.unasked
        {
            word.piece = .init(hash: paper.tag.hash, from: 0, data: paper.data)
        }
        return word
    }

    /// What depends on what the other one has.
    private mutating func speakOfTheirs(_ word: inout HikeWord) {
        guard let theirs else { return }
        if let tag = wantedPaper {
            if reading?.tag != tag { reading = (tag, Data()) }
            word.wants = .init(hash: tag.hash, from: reading?.data.count ?? 0)
        }
        if let want = theirs.wants, let paper = papers.first(where: { $0.tag.hash == want.hash }),
            want.from < paper.data.count
        {
            word.piece = .init(
                hash: want.hash, from: want.from, data: paper.data.dropFirst(want.from).prefix(Self.most.bytes))
        }
        let them = theirs.hike?.outline
        if let incoming, incoming.end == them?.end {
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

    private func hasToSay(at now: Double) -> Bool {
        let since = now - said.at
        // Nobody is there yet to hear of nothing.
        let hasNews = mine != nil || dropped != nil || theirs != nil
        // Still to come: a part of the hike, or a paper.
        if isUnheard && hasNews || incoming != nil || reading != nil || order != nil,
            since >= Times.again[min(max(said.times, 1), Times.again.count) - 1]
        {
            return true
        }
        if askedAt != nil, since >= Times.answerIn { return true }
        guard isRecording else { return false }
        let isEager = theirs?.isWatched ?? false && (mine?.lines.count ?? 0) > said.fixes
        return since >= (isEager ? Times.whenWatched : Times.whenNot)
    }
}
