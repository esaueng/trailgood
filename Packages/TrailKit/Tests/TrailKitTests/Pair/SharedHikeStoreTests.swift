import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// A hike that both devices have, on the disk of each.
struct SharedHikeStoreTests {
    private let phone: HikeStore
    private let watch: HikeStore

    init() throws { (phone, watch) = (HikeStore(root: try temporaryFolder()), HikeStore(root: try temporaryFolder())) }

    private func line(_ t: Double, _ east: Double) -> RawFormat.GPSLine {
        let place = at(east, 0)
        return RawFormat.GPSLine(ts: t, lat: place.latitude, lon: place.longitude, alt: nil, hacc: 5, spd: 1)
    }

    /// `seconds` on foot, begun on the watch.
    private func copy(_ seconds: Int) -> HikeCopy {
        var recording = HikeRecording(hike: testHike(), startedAt: 0, pace: .rule)
        recording.beginStretch(by: .watch, after: 0)
        return HikeCopy(recording, lines: (1...seconds).map { line(Double($0), Double($0)) })
    }

    /// The same, and then on by `side` alone.
    private func went(_ copy: HikeCopy, by side: HikeSide, _ seconds: Int, speed: Double = 1) -> HikeCopy {
        var copy = copy
        copy.recording.beginStretch(by: side, after: copy.lines.count)
        let (last, place) = (copy.lines.last?.ts ?? 0, Double(copy.lines.count))
        for t in 0..<seconds { copy.lines.append(line(last + Double(t + 1), place + speed * Double(t + 1))) }
        return copy
    }

    private func ended(_ copy: HikeCopy, at time: Double? = nil) -> HikeCopy {
        var copy = copy
        copy.recording.end(
            .init(at: time ?? copy.lines.last?.ts ?? 0, distance: copy.walked(after: 0)), fixes: copy.lines.count)
        return copy
    }

    private func parcel(_ copy: HikeCopy, workout: UUID? = nil) throws -> HikeParcel {
        var copy = copy
        copy.recording.healthWorkout = workout
        try watch.take(copy)
        return try watch.parcel(of: copy.recording)
    }

    @Test func takesAHikeWhole() throws {
        let hike = copy(200)
        try phone.take(hike)
        let saved = try #require(phone.saved(hike.recording.id))
        #expect(saved == hike.recording)
        #expect(try phone.copy(of: saved).lines.map(\.ts) == hike.lines.map(\.ts))
        // More is added as to any other.
        let writer = try phone.writer(for: saved)
        writer.append(line(201, 201))
        #expect(writer.flushAndWait())
        #expect(try phone.fixes(of: saved).count == 201)
    }

    /// At whatever moment the power goes, it is either the old one or the new one.
    @Test(arguments: 0..<30) func isNeverHalfOfEach(cutAt: Int) throws {
        let (old, new) = (went(copy(100), by: .phone, 50), went(copy(100), by: .watch, 300))
        var hike = new
        hike.recording.id = old.recording.id
        var stretches = old.recording.stretches ?? []
        stretches[1] = new.recording.stretches![1]
        hike.recording = {
            var recording = old.recording
            var outline = old.outline
            (outline.stretches, outline.fixes) = (stretches, new.lines.count)
            recording.take(outline)
            return recording
        }()
        try phone.take(old)
        var cut = phone
        let left = Counter(cutAt)
        cut.disk.willChange = { if left.next() { throw CocoaError(.fileWriteUnknown) } }
        try? cut.take(hike)
        let there = try #require(phone.saved(hike.recording.id))
        let copy = try phone.copy(of: there)
        #expect(copy.lines.count == (there.stretches == stretches ? 400 : 150))
        #expect(there.stretches == stretches || there.stretches == old.recording.stretches)
    }

    /// With no room left, at whatever moment, the way that was here stays and can go on. Nothing is left lying around either.
    @Test(arguments: 0..<20) func aFullDiskChangesNothing(fullAt: Int) throws {
        let common = copy(100)
        let (mine, theirs) = (went(common, by: .phone, 50), went(common, by: .watch, 50))
        try phone.take(mine)
        var full = phone
        let left = Counter(fullAt)
        full.disk.willWrite = { if left.next() { throw CocoaError(.fileWriteOutOfSpace) } }
        var isTaken = true
        do { try full.take(theirs) } catch { isTaken = false }
        let saved = try #require(phone.saved(mine.recording.id))
        let writer = try phone.writer(for: saved)
        writer.append(line(151, 151))
        #expect(writer.flushAndWait())
        let now = try phone.copy(of: #require(phone.saved(mine.recording.id)))
        #expect(now.recording == (isTaken ? theirs : mine).recording)
        #expect(now.lines == (isTaken ? theirs : mine).lines + [line(151, 151)])
        let rest = try FileManager.default.contentsOfDirectory(atPath: phone.root.appending(path: "Next").path)
        #expect(rest.isEmpty && phone.all().count == 1)
    }

    /// Each part is as the device has it that recorded it, whichever of the two copies stays.
    @Test(arguments: [HikeSide.phone, .watch]) func everyPartIsFromWhoRecordedIt(last: HikeSide) throws {
        let both = ended(went(went(copy(100), by: .phone, 100), by: last, 100))
        var (here, there) = (both, both)
        here.lines[50] = line(51, 5)
        there.lines[150] = line(151, 5)
        try phone.take(here)
        #expect(try phone.receive(parcel(there)))
        let saved = try #require(phone.all().first)
        #expect(try phone.copy(of: saved).lines == both.lines)
    }

    /// What the iPhone had recorded by itself stays there for as long as the hike goes on.
    @Test func throwsNothingAwayBeforeItIsSaved() throws {
        let common = copy(100)
        let (mine, theirs) = (went(common, by: .phone, 50), went(common, by: .watch, 300))
        try phone.take(mine)
        try phone.take(theirs)
        let folder = phone.folder(of: mine.recording)
        func asides() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("aside-") }
        }
        #expect(try asides().count == 1)
        let aside = try Data(contentsOf: folder.appending(path: try asides()[0]))
        #expect(HikeWord.unpack(aside)?.count == 150)
        try phone.save(ended(theirs).recording)
        #expect(try asides().isEmpty)
    }

    @Test func theFileBringsWhatWasMissing() throws {
        let hike = copy(300)
        var behind = hike
        behind.lines = Array(hike.lines.prefix(270))
        behind.recording.beginStretch(by: .phone, after: 270)
        try phone.take(ended(behind, at: 300))
        #expect(try phone.receive(parcel(ended(hike))))
        let saved = try #require(phone.all().first)
        #expect(phone.all().count == 1 && saved.stretches?.count == 1)
        #expect(try phone.fixes(of: saved).count == 300)
    }

    /// As many fixes, begun by the same device, and yet not the same: on a full iPhone fixes of the watch once came after others.
    /// Whatever was recorded on the watch is only let go there when it is here.
    @Test func neverTakesAMixedFileForTheHike() throws {
        let hike = copy(100)
        let (mine, theirs) = (went(hike, by: .phone, 200, speed: 0), went(hike, by: .watch, 200))
        // By its stretches it is the way of the watch, but its fixes are those of the iPhone.
        var mixed = theirs
        mixed.lines = mine.lines
        try phone.take(ended(mixed))
        #expect(try phone.receive(parcel(ended(theirs))))
        let saved = try #require(phone.all().first)
        #expect(try phone.all().count == 1 && phone.copy(of: saved).lines == theirs.lines)
    }

    @Test func theOneThatWalkedFurtherStays() throws {
        let common = copy(100)
        let (car, wrist) = (went(common, by: .phone, 900, speed: 0), went(common, by: .watch, 900))
        try phone.take(ended(car))
        try phone.receive(parcel(ended(wrist)))
        #expect(phone.all().count == 1 && (phone.all().first?.distance ?? 0) > 900)
        // And the other way round.
        let (short, long) = (went(common, by: .watch, 100), went(common, by: .phone, 900))
        try phone.take(ended(long))
        try phone.receive(parcel(ended(short)))
        #expect((phone.all().first?.distance ?? 0) > 900)
    }

    @Test func waitsWhileTheHikeGoesOnHere() throws {
        let common = copy(100)
        try phone.take(went(common, by: .phone, 900))
        let parcel = try parcel(ended(common))
        #expect(try !phone.receive(parcel))
        #expect(
            phone.saved(common.recording.id)?.endedAt == nil && phone.waitingParcel(of: common.recording.id) == parcel)
        var over = went(common, by: .phone, 900)
        over.recording = phone.saved(common.recording.id)!
        try phone.save(ended(over).recording)
        #expect(try phone.receive(parcel) && phone.waitingParcel(of: common.recording.id) == nil)
        #expect((phone.all().first?.distance ?? 0) > 900)
    }

    @Test func aDeletedHikeStaysAway() throws {
        let hike = ended(copy(300))
        try phone.take(hike)
        try phone.delete(hike.recording)
        #expect(try phone.receive(parcel(hike)) && phone.all().isEmpty)
        guard case .dropped(let outline) = phone.known(hike.recording.id) else { return #expect(Bool(false)) }
        #expect(outline.over?.isDropped == true)
    }

    /// Dropped on the iPhone without contact, while the hiker went on with the watch and ended it there.
    @Test func aHikeThatWentOnComesBack() throws {
        let start = copy(40)
        try phone.take(start)
        try phone.delete(start.recording)
        var long = start
        long.lines = copy(2000).lines
        #expect(try phone.receive(parcel(ended(long))))
        #expect(phone.all().count == 1)
    }

    /// The early end was deleted on a full iPhone, so nothing says how much there was of it. The watch went on, and has the only copy
    /// of that. The list can also be from before it said which end came.
    @Test(arguments: [true, false]) func neverSaysItHasAnEndThatNeverCame(isOldList: Bool) throws {
        let early = ended(copy(300))
        let late = ended(went(copy(300), by: .watch, 900))
        var there = late
        there.recording.id = early.recording.id
        #expect(try phone.receive(parcel(early)))
        let files = FileManager.default
        try phone.delete(early.recording)
        try? files.removeItem(at: phone.root.appending(path: "gone.json"))
        let list = phone.root.appending(path: "received.json")
        if isOldList { try JSONEncoder().encode([early.recording.id]).write(to: list) }
        #expect(try phone.receive(parcel(there)))
        let saved = try #require(phone.saved(early.recording.id))
        #expect(try saved.endedAt == there.recording.endedAt && phone.copy(of: saved).lines == there.lines)
        // Once that was here too, neither comes back.
        try phone.delete(saved)
        try? files.removeItem(at: phone.root.appending(path: "gone.json"))
        #expect(try phone.receive(parcel(there)) && phone.receive(parcel(early)) && phone.all().isEmpty)
    }

    /// A list from before it said which end came is still read, with all that is in it.
    @Test func anOldListOfWhatCameIsKept() throws {
        // As the app recorded before a hike could be on two devices.
        let hike = ended(
            HikeCopy(HikeRecording(hike: testHike(), startedAt: 0, pace: .rule), lines: copy(300).lines))
        let list = phone.root.appending(path: "received.json")
        try JSONEncoder().encode([UUID(), hike.recording.id]).write(to: list)
        #expect(try phone.receive(parcel(ended(copy(200)))) && phone.receive(parcel(hike)))
        #expect(phone.all().count == 1 && phone.saved(hike.recording.id) == nil)
    }

    /// It ended on the watch while this iPhone was full, and nobody has it open here any more.
    @Test func theFileFinishesAHikeThatIsNotOpen() throws {
        let hike = copy(300)
        var behind = hike
        behind.lines = Array(hike.lines.prefix(270))
        try phone.take(behind)
        let parcel = try parcel(ended(hike))
        #expect(try !phone.receive(parcel) && phone.receive(parcel, isOpen: false))
        let saved = try #require(phone.all().first)
        #expect(try phone.all().count == 1 && saved.endedAt == 300 && phone.copy(of: saved).lines == hike.lines)
        #expect(phone.waitingParcel(of: saved.id) == nil)
    }

    /// The iPhone has every fix. Then the hiker stood still, made a break and ended it on the watch, and none of that got here. However
    /// the iPhone came to close it, that was only a guess.
    @Test(arguments: [false, true]) func theRealEndCountsMoreThanAGuess(isClosed: Bool) throws {
        let hike = copy(300)
        try phone.take(hike)
        if isClosed { try phone.close(hike.recording) }
        #expect(phone.saved(hike.recording.id)?.endedAt == (isClosed ? 300 : nil))
        var there = hike
        there.recording.pause(at: 400)
        there = ended(there, at: 900)
        #expect(try phone.receive(parcel(there), isOpen: false))
        let saved = try #require(phone.all().first)
        #expect(try phone.all().count == 1 && phone.copy(of: saved).lines == hike.lines)
        #expect(saved.endedAt == 900 && saved.pauses == there.recording.pauses && saved.isEndGuessed == nil)
        // Its receipt says no more than that.
        #expect(try phone.receive(parcel(there)))
        #expect(phone.all() == [saved])
    }

    /// The iPhone still shows the hike when its file comes from the watch, which had only closed it. Or it has gone on by itself
    /// for a little, and takes the one of the watch. Or it was about to, and only ends its own.
    @Test(arguments: [nil, 10, 0]) func aGuessIsStillOneOnTheOtherDevice(wentOn: Int?) throws {
        let hasGoneOn = wentOn ?? 0 > 0
        let hike = copy(300)
        let there = hasGoneOn ? went(hike, by: .watch, 100) : hike
        try watch.take(there)
        var pair = HikePair(side: .phone)
        pair.begin(wentOn.map { went(hike, by: .phone, $0) } ?? hike, papers: [], at: 310)
        let steps = pair.hear(try watch.parcel(of: watch.close(there.recording)), at: 1000)
        var taken = hike.recording
        switch try #require(steps.last) {
        case .append(_, let recording, _): taken = recording
        case .follow(let copy, _): taken = copy.recording
        case .end(let at, let isGuess, _): taken.end(.init(at: at, distance: 300), fixes: 300, isGuess: isGuess)
        default: Issue.record("It doesn't end")
        }
        #expect(taken.endedAt == (hasGoneOn ? 400 : 300) && taken.isEndGuessed == true)
        // So it is put right by what the hiker said, which comes later.
        try phone.take(HikeCopy(taken, lines: there.lines))
        var real = there
        real.recording.pause(at: 500)
        real = ended(real, at: 900)
        #expect(try phone.receive(parcel(real), isOpen: false))
        #expect(phone.all().map(\.endedAt) == [900])
    }

    /// Two that ended in the same way are the same, also when only one of them knows that for sure.
    @Test func knowingTheEndIsNoDifference() throws {
        let hike = ended(copy(300))
        var guess = hike.outline
        guess.over?.isGuess = true
        #expect(guess != hike.outline && guess.relation(to: hike.outline) == .same)
        #expect(hike.outline.relation(to: guess) == .same)
        guess.over?.at = 299
        #expect(guess.relation(to: hike.outline) == .apart)
    }

    /// The hiker ended it on the watch when the iPhone thought, to the second. From then on that is no guess, so nothing replaces it.
    @Test(arguments: [nil, UUID()]) func aGuessThatWasRightIsNoneAnyMore(workout: UUID?) throws {
        let hike = copy(300)
        try phone.take(hike)
        let closed = try phone.close(hike.recording)
        #expect(closed.isEndGuessed == true)
        let end = HikeTracker.End(at: 300, distance: closed.distance ?? 0, movingTime: closed.movingTime ?? 0)
        // Said by the watch, but as little sure.
        var (there, guess) = (hike, hike)
        there.recording.end(end, fixes: 300)
        guess.recording.end(end, fixes: 300, isGuess: true)
        try phone.receive(parcel(guess))
        #expect(phone.all().map(\.isEndGuessed) == [true])
        try phone.receive(parcel(there, workout: workout))
        let saved = try #require(phone.all().first)
        #expect(saved.endedAt == 300 && saved.isEndGuessed == nil && saved.healthWorkout == workout)
        try phone.receive(parcel(ended(hike, at: 900)))
        #expect(phone.all().map(\.endedAt) == [300])
    }

    /// Ended by the hiker on the iPhone, and only closed on the watch.
    @Test func aGuessNeverReplacesTheRealEnd() throws {
        let hike = copy(300)
        var here = hike
        here.recording.pause(at: 400)
        here = ended(here, at: 900)
        try phone.take(here)
        try watch.take(hike)
        let closed = try watch.close(hike.recording)
        #expect(closed.isEndGuessed == true)
        try phone.receive(watch.parcel(of: closed))
        #expect(phone.all().map(\.endedAt) == [900] && phone.all().first?.pauses == here.recording.pauses)
    }

    @Test func theWorkoutOfTheWatchStaysTheOnlyOne() throws {
        let hike = ended(copy(300))
        var here = hike
        here.recording.healthWorkout = UUID()
        try phone.take(here)
        let workout = UUID()
        try phone.receive(parcel(hike, workout: workout))
        let saved = try #require(phone.all().first)
        #expect(saved.healthWorkout == workout && saved.isWorkoutOfWatch == true)
        #expect(phone.leftover(of: hike.recording.id) == .others(than: workout))
    }

    /// Without a workout on the watch the iPhone doesn't wait any longer for one.
    @Test func thePhoneSavesItWhenTheWatchHasNone() throws {
        var hike = ended(copy(300))
        hike.recording.workoutComesUntil = Date.now.timeIntervalSince1970 + 3600
        try phone.take(hike)
        hike.recording.workoutComesUntil = nil
        try phone.receive(parcel(hike))
        #expect(phone.all().first?.workoutComesUntil == nil && phone.all().count == 1)
    }

    private final class Counter: @unchecked Sendable {
        private var left: Int
        init(_ left: Int) { self.left = left }
        /// Everything from then on fails.
        func next() -> Bool {
            left -= 1
            return left < 0
        }
    }
}
