import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// More of them with `PAIR_SEEDS=1000`, after a change to the rules.
private let seeds = ProcessInfo.processInfo.environment["PAIR_SEEDS"].flatMap(Int.init) ?? 60

struct HikePairTests {
    private let hike = testHike([[at(0, 0), at(20_000, 0)]])

    private func started(on side: HikeSide, trouble: Double = 0, seed: UInt64 = 1) throws -> TwoDevices {
        let both = TwoDevices(seed: seed)
        both.trouble = trouble
        try both[side].start(hike, at: both.now)
        return both
    }

    @Test(arguments: [HikeSide.phone, .watch]) func startedOnOneShowsOnTheOther(side: HikeSide) throws {
        let both = try started(on: side)
        both.run(5)
        let other = both[side.other]
        #expect(other.shown?.recording.id == both[side].shown?.recording.id)
        #expect(other.pair.isFollowing && !other.isLocating && !both[side].pair.isFollowing)
        #expect(other.shown?.recording.hikeName == hike.name)
        both.run(600)
        #expect(abs((other.shown?.lines.count ?? 0) - 605) <= 31)
        // As soon as somebody looks at it.
        other.pair.isWatched = true
        both.run(1)
        #expect(abs((other.shown?.lines.count ?? 0) - 606) <= 1)
        both.run(60)
        #expect((both[side].shown?.lines.count ?? 0) - (other.shown?.lines.count ?? 0) <= 3)
    }

    @Test(arguments: [HikeSide.phone, .watch], [HikeSide.phone, .watch])
    func pauseGoOnAndEndWorkOnBoth(recorder: HikeSide, presser: HikeSide) throws {
        let both = try started(on: recorder)
        both.run(300)
        both[presser].press(.pause, at: both.now)
        both.run(2)
        #expect(both.phone.shown?.recording.isPaused == true && both.watch.shown?.recording.isPaused == true)
        both.run(200)
        both[presser].press(.goOn, at: both.now)
        both.run(2)
        #expect(both.phone.shown?.recording.isPaused == false && both.watch.shown?.recording.isPaused == false)
        both.run(300)
        both[presser].press(.end, at: both.now)
        both.run(2)
        #expect(!both.phone.isHiking && !both.watch.isHiking)
        let (phone, watch) = (both.phone.saved.values.first, both.watch.saved.values.first)
        #expect(TwoDevices.areSame(phone, watch))
        #expect(phone?.recording.pauses?.count == 1 && phone?.recording.stretches?.count == 1)
        #expect((400...405).contains(phone?.recording.duration(at: 0).rounded() ?? 0) == false)
        #expect((598...606).contains(phone?.recording.duration(at: 0) ?? 0))
    }

    /// The Action button starts a hike only after the iPhone has said that it has none, and that has to be the answer.
    @Test func onlyWhatIsSaidAfterTheQuestionAnswersIt() throws {
        var (phone, watch) = (HikePair(side: .phone), HikePair(side: .watch))
        func say(_ from: inout HikePair, _ now: Double) throws -> HikeWord {
            let word = from.speak(at: now, isAsking: true)
            return try #require(word)
        }
        _ = phone.hear(try say(&watch, 1), at: 1)
        _ = watch.hear(try say(&phone, 2), at: 2)
        let onItsWay = try say(&phone, 3)
        #expect(watch.hasHeard)
        let question = watch.ask()
        let word = try say(&watch, 4)
        #expect(!watch.isAnswered(question))
        _ = watch.hear(onItsWay, at: 5)
        #expect(!watch.isAnswered(question))

        let recording = HikeRecording(hike: hike, startedAt: 5, pace: .rule)
        phone.begin(HikeCopy(recording, lines: []), papers: [], at: 5)
        _ = phone.hear(word, at: 6)
        #expect(!watch.hasHikeThere)
        _ = watch.hear(try say(&phone, 7), at: 7)
        #expect(watch.isAnswered(question) && watch.hasHikeThere)
        let next = watch.ask()
        #expect(!watch.isAnswered(next))
    }

    @Test(arguments: [HikeSide.phone, .watch]) func theWayBackIsShared(side: HikeSide) throws {
        let both = try started(on: side)
        both.run(100)
        let id = try #require(both[side].shown?.recording.id)
        both[side.other].pair.lead(.init(wantsWayBack: true, walksOn: false, at: both.now), of: id)
        both.run(1)
        #expect(both[side].way?.wantsWayBack == true)
        both[side].pair.lead(.init(wantsWayBack: false, walksOn: false, at: both.now), of: id)
        both.run(1)
        #expect(both[side.other].way?.wantsWayBack == false)
    }

    /// The watch couldn't open the trail any more, and goes on without it. The iPhone still has the trail and its closures, and nothing it
    /// says about them changes. Whoever records, the watch keeps in mind that it can't.
    @Test func aTrailThatOnlyTheWatchHasLost() throws {
        let both = try started(on: .watch)
        both.run(200)
        let id = try #require(both.phone.shown?.recording.id)
        both.watch.quit()
        both.run(5)
        let lost = try #require(both.watch.shown?.recording.withoutTrail)
        both.watch.shown?.recording = lost
        both.watch.paper = nil
        both.watch.open(at: both.now)
        both.run(200)
        func check(_ phone: HikeRecording?, _ watch: HikeRecording?) {
            #expect(phone?.id == id && phone?.hikeID == hike.id && phone?.hasLostTrail == nil)
            #expect(watch?.id == id && watch?.hasNoTrail == true && watch?.hasLostTrail == true)
        }
        #expect(both.phone.pair.isFollowing)
        check(both.phone.shown?.recording, both.watch.shown?.recording)
        // The iPhone goes on alone, and the watch then shows what comes from there.
        both.isConnected = false
        both.watch.quit()
        both.run(400)
        both.isConnected = true
        both.watch.open(at: both.now)
        both.run(120)
        check(both.phone.shown?.recording, both.watch.shown?.recording)
        both.phone.press(.end, at: both.now)
        both.run(5)
        check(both.phone.saved[id]?.recording, both.watch.saved[id]?.recording)
        both.bringFile(of: id)
        check(both.phone.saved[id]?.recording, both.watch.saved[id]?.recording)
    }

    /// The hiker takes the watch along, and leaves the iPhone in the car.
    @Test func thePhoneInTheCarLoses() throws {
        let both = try started(on: .phone)
        both.run(120)
        both.isConnected = false
        both.phone.isLeftBehind = true
        both.run(1800)
        #expect(both.watch.notes == ["took over"] && both.watch.isLocating && both.phone.isLocating)
        #expect(both.watch.pair.lostSince != nil)
        both.isConnected = true
        both.run(90)
        #expect(both.watch.isLocating && !both.phone.isLocating && both.phone.pair.isFollowing)
        both.phone.pair.isWatched = true
        both.run(4)
        #expect(both.phone.shown?.recording.stretches == both.watch.shown?.recording.stretches)
        both.watch.press(.end, at: both.now)
        both.run(2)
        let saved = both.phone.saved.values.first
        #expect(TwoDevices.areSame(saved, both.watch.saved.values.first) && both.phone.saved.count == 1)
        // All of the way once, but for what was walked before the watch took over.
        #expect((saved?.recording.distance ?? 0) > 2300 && (saved?.recording.distance ?? 0) < 1.03 * both.east)
    }

    /// Both walk the same way without contact: only one of the two counts.
    @Test(arguments: [HikeSide.phone, .watch]) func nothingCountsTwice(side: HikeSide) throws {
        let both = try started(on: side)
        both.run(300)
        both.isConnected = false
        both.run(900)
        #expect(both.phone.isLocating && both.watch.isLocating)
        both.isConnected = true
        both.run(40)
        #expect(both.phone.isLocating != both.watch.isLocating)
        // The one that went on without a gap.
        #expect(both[side].isLocating)
        both.phone.press(.end, at: both.now)
        both.run(3)
        let saved = both.phone.saved.values.first
        #expect(TwoDevices.areSame(saved, both.watch.saved.values.first))
        #expect(abs((saved?.recording.distance ?? 0) - both.east) < 0.03 * both.east)
    }

    @Test func aPausedHikeIsNotTakenOver() throws {
        let both = try started(on: .phone)
        both.run(100)
        both.phone.press(.pause, at: both.now)
        both.run(5)
        both.isConnected = false
        both.run(3000)
        #expect(!both.watch.isLocating && both.watch.shown?.recording.isPaused == true)
        // The hiker goes on, on the wrist.
        both.watch.press(.goOn, at: both.now)
        both.run(6)
        #expect(both.watch.isLocating && both.watch.shown?.recording.isPaused == false)
        both.run(300)
        both.isConnected = true
        both.run(40)
        #expect(both.phone.shown?.recording.isPaused == false && !both.phone.isLocating && both.watch.isLocating)
    }

    /// The link can take seconds. So one word is enough to show a hike.
    @Test func oneWordIsEnough() throws {
        var recording = HikeRecording(hike: hike, startedAt: 1000, pace: .rule)
        recording.beginStretch(by: .phone, after: 0)
        var (phone, watch) = (HikePair(side: .phone), HikePair(side: .watch))
        phone.begin(
            HikeCopy(recording, lines: []), papers: [try HikePaper(.hike, HandedHike(hike, recording))], at: 1000)
        let first = phone.speak(at: 1000)
        let word = try #require(first)
        let steps = watch.hear(try HikeWord(encoded: word.encoded()), at: 1001)
        guard case .follow(let copy, let handed)? = steps.first else { return #expect(Bool(false), "Shows nothing") }
        #expect(copy.recording.id == recording.id && handed?.hike == hike)
        // It says so only once the hike is on its disk.
        #expect(!watch.isFollowing && watch.mine == nil)
        watch.hasTaken(recording.id, at: 1001)
        #expect(watch.isFollowing)
        // Once that is known it isn't sent again.
        let answer = watch.speak(at: 1001)
        _ = phone.hear(try #require(answer), at: 1002)
        #expect(phone.speak(at: 1040)?.piece == nil)
        // One that was deleted here stays away, and doesn't stand in the way of the next one.
        var other = HikePair(side: .watch)
        var gone = recording.outline(fixes: 0)
        gone.over = .init(at: 1000, distance: 0, isDropped: true)
        #expect(other.hear(word, at: 1001) { _ in .dropped(gone) }.isEmpty && !other.isFollowing)
        var next = HikeRecording(hike: hike, startedAt: 2000, pace: .rule)
        next.beginStretch(by: .phone, after: 0)
        var again = HikePair(side: .phone)
        again.begin(HikeCopy(next, lines: []), papers: [try HikePaper(.hike, HandedHike(hike, next))], at: 2000)
        let second = again.speak(at: 2000)
        _ = other.hear(try #require(second), at: 2001)
        other.hasTaken(next.id, at: 2001)
        #expect(other.isFollowing)
    }

    /// A watch without a workout sleeps with the wrist down. Nobody could answer it then, so that isn't lost contact.
    @Test(arguments: [true, false]) func sleepIsNotSilence(hasSaidSomething: Bool) throws {
        let both = try started(on: .phone)
        both.run(100)
        let start = both.now
        var pair = both.watch.pair
        if hasSaidSomething {
            #expect(try pair.say(.pause, of: #require(both.watch.shown?.recording.id), at: start).isEmpty)
        }
        _ = pair.speak(at: start)
        #expect(pair.tick(at: start + 1, mayLocate: true).isEmpty)
        // The wrist goes up again.
        #expect(pair.tick(at: start + 400, mayLocate: true).isEmpty)
        #expect(pair.isFollowing && pair.lostSince == nil && pair.speak(at: start + 400)?.asks == true)
        #expect(pair.tick(at: start + 403, mayLocate: true).isEmpty)
        // Awake, and still no answer.
        _ = pair.tick(at: start + 407, mayLocate: true)
        #expect(!pair.isFollowing == hasSaidSomething)
        _ = pair.tick(at: start + 411, mayLocate: true)
        #expect(!pair.isFollowing)
    }

    /// Said on the device without contact. It ends there, and the other one ends too unless the hiker has gone on with it.
    @Test func endedWithoutContact() throws {
        let both = try started(on: .watch)
        both.run(600)
        both.isConnected = false
        both.phone.press(.end, at: both.now)
        both.run(8)
        #expect(!both.phone.isHiking && both.phone.saved.count == 1 && both.watch.isHiking)
        both.speed = 0
        both.run(300)
        both.isConnected = true
        both.run(31)
        #expect(!both.watch.isHiking && both.watch.question == nil && both.watch.saved.count == 1)
    }

    @Test func aHikeThatGoesOnIsNeverEndedSilently() throws {
        let both = try started(on: .watch)
        both.run(600)
        both.isConnected = false
        both.phone.press(.end, at: both.now)
        both.run(1200)
        let id = try #require(both.phone.saved.keys.first)
        both.isConnected = true
        both.run(31)
        #expect(both.watch.isHiking && both.watch.question?.isDropped == false)
        both.watch.question = nil
        both.watch.pair.keep(try #require(both.watch.shown?.recording.id))
        both.run(5)
        #expect(both.phone.shown?.recording.id == id && both.phone.saved.isEmpty && both.phone.pair.isFollowing)
        both.run(100)
        both.phone.press(.end, at: both.now)
        both.run(3)
        #expect(both.phone.saved.count == 1 && both.watch.saved.count == 1)
        #expect(abs((both.phone.saved[id]?.recording.distance ?? 0) - both.east) < 0.03 * both.east)
    }

    @Test func droppedWithoutContactAsksWhoeverHasWalked() throws {
        let both = try started(on: .phone)
        both.run(60)
        both.isConnected = false
        both.phone.press(.drop, at: both.now)
        both.run(700)
        #expect(both.watch.isLocating)
        both.isConnected = true
        both.run(31)
        #expect(both.watch.question?.isDropped == true && both.watch.isHiking)
        both.watch.pair.keep(try #require(both.watch.shown?.recording.id))
        both.run(5)
        #expect(both.phone.pair.isFollowing)
    }

    @Test(arguments: [HikeSide.phone, .watch], [HikeSide.phone, .watch])
    func droppedOnOneIsGoneOnBoth(recorder: HikeSide, presser: HikeSide) throws {
        let both = try started(on: recorder)
        both.run(40)
        both[presser].press(.drop, at: both.now)
        both.run(3)
        #expect(!both.phone.isHiking && !both.watch.isHiking && both.phone.saved.isEmpty && both.watch.saved.isEmpty)
        both.run(200)
        #expect(!both.phone.isHiking && !both.watch.isHiking)
    }

    @Test(arguments: [HikeSide.phone, .watch], [HikeSide.phone, .watch])
    func closedInTheMiddle(recorder: HikeSide, closed: HikeSide) throws {
        let both = try started(on: recorder)
        both.run(300)
        both[closed].quit()
        both.run(20)
        both[closed].open(at: both.now)
        both.run(35)
        #expect(both[recorder].isLocating && both[recorder.other].pair.isFollowing)
        both[recorder.other].press(.end, at: both.now)
        both.run(3)
        #expect(TwoDevices.areSame(both.phone.saved.values.first, both.watch.saved.values.first))
        #expect(both.phone.saved.count == 1)
    }

    /// An empty battery on the recorder.
    @Test(arguments: [HikeSide.phone, .watch]) func theOtherGoesOnAlone(side: HikeSide) throws {
        let both = try started(on: side)
        both.run(600)
        both[side].isOn = false
        both.run(1200)
        let left = both[side.other]
        #expect(left.isLocating && left.pair.lostSince != nil)
        #expect((left.shown?.lines.count ?? 0) > 1650)
        left.press(.end, at: both.now)
        #expect(left.saved.count == 1)
    }

    /// In the background iOS doesn't let the iPhone begin with GPS.
    @Test func itWaitsUntilItMayLocate() throws {
        let both = try started(on: .watch)
        both.phone.mayLocate = false
        both.run(100)
        both.watch.isOn = false
        both.run(200)
        #expect(!both.phone.isLocating && both.phone.pair.lostSince != nil)
        both.phone.mayLocate = true
        both.run(1)
        #expect(both.phone.isLocating)
    }

    @Test func afterAnHourItAsks() throws {
        let both = try started(on: .watch)
        both.phone.mayLocate = false
        both.run(100)
        both.watch.isOn = false
        both.run(4000)
        both.phone.mayLocate = true
        both.run(5)
        #expect(!both.phone.isLocating && both.phone.asksIfStillHiking)
    }

    @Test func aHikeThatHasJustBegunGivesWay() throws {
        let both = TwoDevices()
        both.isConnected = false
        try both.phone.start(hike, at: both.now)
        both.run(400)
        try both.watch.start(testHike(), at: both.now)
        both.run(20)
        both.isConnected = true
        both.run(31)
        #expect(both.watch.notes == ["gave way"])
        #expect(both.watch.shown?.recording.id == both.phone.shown?.recording.id && both.watch.saved.isEmpty)
    }

    @Test func twoLongHikesStayApart() throws {
        let both = TwoDevices()
        both.isConnected = false
        try both.phone.start(hike, at: both.now)
        try both.watch.start(testHike(), at: both.now)
        both.run(700)
        both.isConnected = true
        both.run(100)
        #expect(both.phone.isLocating && both.watch.isLocating && both.phone.pair.elsewhere != nil)
        #expect(both.watch.shown?.recording.id != both.phone.shown?.recording.id)
    }

    /// The next hike on the watch, while the iPhone has never heard how the last one ended.
    @Test func theNextHikeReplacesTheLast() throws {
        let both = try started(on: .watch)
        both.phone.mayLocate = false
        both.run(700)
        both.isConnected = false
        both.watch.press(.end, at: both.now)
        try both.watch.start(testHike(), at: both.now)
        both.isConnected = true
        both.run(31)
        #expect(both.phone.shown?.recording.id == both.watch.shown?.recording.id)
        #expect(both.phone.saved.count == 1)
    }

    /// The app stays open after a hike. The next one begins on the other device, and is one of its own: nothing of the last one
    /// may be in it, and that stays as it was saved.
    @Test(arguments: [HikeSide.phone, .watch], [true, false])
    func theNextHikeIsNotWrittenIntoTheLast(next: HikeSide, hasContact: Bool) throws {
        let both = try started(on: next.other)
        both.run(300)
        both.isConnected = hasContact
        both[next.other].press(.end, at: both.now)
        both.run(hasContact ? 5 : 1)
        let last = try #require(both[next.other].saved.values.first)
        // The other one can still be following the last one, or have ended it as well.
        if !hasContact { both[next].press(.end, at: both.now) }
        both.run(10)
        try both[next].start(testHike(), at: both.now)
        let id = try #require(both[next].shown?.recording.id)
        both.isConnected = true
        both.run(60)
        let other = both[next.other]
        #expect(other.shown?.recording.id == id && other.pair.mine?.recording.id == id && other.pair.isFollowing)
        #expect(other.shown?.lines.first?.ts == both[next].shown?.lines.first?.ts)
        #expect(TwoDevices.areSame(other.saved[last.recording.id], last))
        both[next].press(.end, at: both.now)
        both.run(3)
        #expect(both.phone.saved.count == 2 && both.watch.saved.count == 2)
        #expect(TwoDevices.areSame(both.phone.saved[id], both.watch.saved[id]))
        #expect(TwoDevices.areSame(other.saved[last.recording.id], last))
    }

    /// What the hiker does with the last hike never counts for the next one, whichever they hear of first.
    @Test(arguments: [HikeWord.Order.Kind.drop, .end, .pause, .goOn])
    func anOrderIsOnlyForItsHike(kind: HikeWord.Order.Kind) throws {
        let both = try started(on: .watch)
        both.run(300)
        let first = try #require(both.watch.shown?.recording.id)
        both.isConnected = false
        both.watch.press(.end, at: both.now)
        try both.watch.start(testHike(), at: both.now)
        let second = try #require(both.watch.shown?.recording.id)
        if kind == .goOn { both.watch.press(.pause, at: both.now) }
        both.run(2)
        both.phone.press(kind, at: both.now)
        #expect(both.phone.pair.isWaiting && both.phone.shown?.recording.id == first)
        both.isConnected = true
        both.run(40)
        #expect(both.watch.shown?.recording.id == second && both.watch.dropped.isEmpty)
        #expect(both.watch.shown?.recording.isPaused == (kind == .goOn))
        #expect(both.phone.shown?.recording.id == second && both.watch.saved[first] != nil)
        // What they wanted for the first one is done with that.
        #expect((both.phone.saved[first] == nil) == (kind == .drop))
    }

    @Test func aLongHikeArrivesWhole() throws {
        let both = try started(on: .watch)
        both.phone.isOn = false
        both.run(9000)
        both.phone.isOn = true
        both.run(35)
        #expect(both.phone.shown != nil)
        #expect(both.phone.shown?.lines.prefix(9000).map(\.ts) == both.watch.shown?.lines.prefix(9000).map(\.ts))
    }

    /// An older app never answers.
    @Test func anOlderAppChangesNothing() throws {
        let both = try started(on: .phone)
        both.watch.isOn = false
        both.run(500)
        #expect(both.phone.isLocating && both.phone.shown?.lines.count == 500 && !both.phone.pair.isFollowing)
        both.phone.press(.end, at: both.now)
        #expect(both.phone.saved.count == 1)
    }

    /// What it costs while nobody looks at the other device, and while somebody does.
    @Test func howMuchIsSaid() throws {
        let both = try started(on: .watch)
        both.run(60)
        func hour(watched: Bool) -> (words: Int, bytes: Int) {
            both.phone.pair.isWatched = watched
            let before = (both.watch.sentWords, both.watch.sentBytes)
            both.run(3600)
            return (both.watch.sentWords - before.0, both.watch.sentBytes - before.1)
        }
        let (idle, watched) = (hour(watched: false), hour(watched: true))
        print("An hour from the watch: \(idle) unwatched, \(watched) watched")
        #expect(idle.words < 150 && watched.words < 1300)
    }

    /// One hike after the other, begun, ended and discarded on either device, with a bad link and now and then a full disk. Nothing
    /// of one hike is ever in another, what was saved stays as it was, and only what the hiker discards is gone.
    @Test(arguments: 0..<seeds) func manyHikesStayApart(seed: Int) throws {
        let both = TwoDevices(seed: UInt64(seed) &+ 5000)
        both.trouble = 0.2
        var begun: [UUID: Double] = [:]
        for _ in 0..<60 {
            let side = both.pick(0..<2) == 0 ? HikeSide.phone : .watch
            let device = both[side]
            switch both.pick(0..<12) {
            case 0, 1: both.isConnected.toggle()
            case 2, 3, 4:
                if device.shown != nil || device.isFull || !device.isOn { break }
                try device.start(testHike(), at: both.now)
                begun[device.shown!.recording.id] = both.now
            case 5, 6: device.press(.end, at: both.now)
            case 7: device.press(.drop, at: both.now)
            case 8: device.press(both.pick(0..<2) == 0 ? .pause : .goOn, at: both.now)
            case 9: device.isFull.toggle()
            case 10:
                device.quit()
                both.run(both.pick(1..<30))
                device.open(at: both.now)
            default:
                guard device.question != nil, let id = device.shown?.recording.id else { break }
                device.question = nil
                device.pair.keep(id)
            }
            both.run(both.pick(0..<3) == 0 ? both.pick(1..<4) : both.pick(4..<200))
        }
        (both.phone.isFull, both.watch.isFull, both.isConnected, both.trouble) = (false, false, true, 0)
        both.run(150)
        let letGo = both.phone.letGo.union(both.watch.letGo)
        for (id, start) in begun {
            let copies = [both.phone, both.watch].flatMap {
                [$0.saved[id], $0.shown?.recording.id == id ? $0.shown : nil]
            }
            .compactMap(\.self)
            #expect(!copies.isEmpty || letGo.contains(id), "Lost")
            for copy in copies {
                let times = copy.lines.map(\.ts)
                #expect(zip(times, times.dropFirst()).allSatisfy(<))
                // One that was ended without an answer keeps the few fixes until that was heard. They don't count.
                let end = (copy.recording.endedAt ?? .infinity) + HikeBranch.hikesOn / both.speed + 1
                let isItsOwn = copy.recording.startedAt == start && times.allSatisfy { start < $0 && $0 <= end }
                #expect(
                    isItsOwn, "\(start) to \(copy.recording.endedAt ?? 0): \(times.first ?? 0) to \(times.last ?? 0)")
            }
        }
        for device in [both.phone, both.watch] {
            #expect(!device.notes.contains("not this hike") && !device.notes.contains("nothing to show"))
        }
        // In the end both show the same one, unless there are two.
        if let phone = both.phone.shown, let watch = both.watch.shown, phone.recording.id == watch.recording.id {
            #expect(both.phone.isLocating != both.watch.isLocating || phone.recording.isPaused)
        }
    }

    /// Everything at once: a bad link, hours without one, apps that are closed, and a hiker who presses here and there. Whatever
    /// happens, both have the same hike in the end, and nothing of the way is missing or counted twice.
    @Test(arguments: 0..<seeds) func neverMixesOrLosesAnything(seed: Int) throws {
        let both = try started(on: seed % 2 == 0 ? .phone : .watch, trouble: 0.25, seed: UInt64(seed))
        let id = try #require(both.phone.shown?.recording.id ?? both.watch.shown?.recording.id)
        both.run(120)
        for _ in 0..<25 {
            switch both.pick(0..<8) {
            case 0: both.isConnected.toggle()
            case 1: both[both.pick(0..<2) == 0 ? .phone : .watch].press(.pause, at: both.now)
            case 2, 3: both[both.pick(0..<2) == 0 ? .phone : .watch].press(.goOn, at: both.now)
            case 4:
                let device = both[both.pick(0..<2) == 0 ? .phone : .watch]
                device.quit()
                both.run(both.pick(1..<40))
                device.open(at: both.now)
            case 5: both.phone.pair.isWatched.toggle()
            default: break
            }
            both.run(both.pick(1..<240))
        }
        both.isConnected = true
        for side in [HikeSide.phone, .watch] {
            both[side].press(.goOn, at: both.now)
            both.run(20)
        }
        // On a bad link one of them can lose contact at any moment, also right now.
        both.trouble = 0
        both.run(200)
        #expect(both.phone.isLocating != both.watch.isLocating)
        let isThis = both.phone.shown?.recording.id == id && both.watch.shown?.recording.id == id
        #expect(isThis)
        both[seed % 3 == 0 ? .phone : .watch].press(.end, at: both.now)
        both.run(120)
        // Over on both, if one of them had to end it without an answer. Then the file from the watch says the rest.
        let hasEnded = !both.phone.isHiking && !both.watch.isHiking && both.phone.saved.count == 1
        #expect(hasEnded && both.phone.question == nil && both.watch.question == nil)
        both.bringFile(of: id)
        let phone = try #require(both.phone.saved[id])
        let isAll = phone.lines.last.map { both.now - 120 - $0.ts < 12 } ?? false
        func outline(_ copy: HikeCopy?) -> String {
            let parts = copy?.recording.stretches?.map { "\($0.by) from \($0.from.fixes)" } ?? []
            return "\(copy?.lines.count ?? 0) fixes, \(parts), over \(copy?.recording.endedAt ?? 0)"
        }
        #expect(
            isAll, "At \(both.now): iPhone \(outline(both.phone.saved[id])), watch \(outline(both.watch.saved[id]))")
        // In their order, and none twice.
        let times = phone.lines.map(\.ts)
        #expect(zip(times, times.dropFirst()).allSatisfy(<))
        #expect((phone.recording.distance ?? 0) < 1.05 * both.east)
        #expect(both.phone.notes.allSatisfy { $0 == "took over" } && both.watch.notes.allSatisfy { $0 == "took over" })
    }
}
