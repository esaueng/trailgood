import Foundation
import Synchronization
import Testing
import WaterKit

@testable import TrailKit

/// What of a hike goes into Apple Health.
struct HikeWorkoutTests {
    private let store: HikeStore
    init() throws { store = HikeStore(root: try temporaryFolder()) }

    @Test func isTheHikeThatTheAppShows() throws {
        // Two walks of 20 minutes with a break of 10 in between.
        let hike = try saveHike(in: store, startedAt: 1000, walked: [0...1200, 1800...3000])
        let workout = try #require(try store.workout(of: hike))
        #expect(workout.id == hike.id)
        #expect(workout.start == 1000 && workout.end == 4000)
        #expect(workout.breaks == [.init(from: 2200, to: 2800)])
        let time = workout.end - workout.start - workout.breaks.reduce(0) { $0 + $1.to - $1.from }
        #expect(time == hike.duration(at: 9999) && time == 2400)

        let distance = try #require(hike.distance)
        #expect(abs(distance - 2400) < 30)
        #expect(abs(workout.stretches.reduce(0) { $0 + $1.distance } - distance) < 0.001)
        #expect(workout.stretches.count >= 8)
        #expect(workout.stretches.allSatisfy { $0.to > $0.from && $0.distance > 0 })
        // Nothing was walked in the break, and nothing twice.
        #expect(workout.stretches.allSatisfy { $0.to <= 2200 || $0.from >= 2800 })
        #expect(zip(workout.stretches, workout.stretches.dropFirst()).allSatisfy { $0.to <= $1.from })
        #expect(workout.stretches.allSatisfy { abs($0.distance / ($0.to - $0.from) - 1) < 0.1 })
    }

    @Test func theRouteIsTheRecordedFixes() throws {
        let hike = try saveHike(in: store, startedAt: 1000, walked: [0...700], roughAt: [300])
        let route = try #require(try store.workout(of: hike)).route
        let recorded = try store.fixes(of: hike)
        // As they were recorded, with their time and accuracy, but not the rough one.
        #expect(route.allSatisfy { recorded.contains($0) })
        #expect(!route.contains { $0.t == 1300 })
        #expect(route.count >= 690)
        #expect(route.first?.t == 1000 && route.first?.horizontalAccuracy == 5 && route.first?.altitude == 180)
        #expect(zip(route, route.dropFirst()).allSatisfy { $0.t < $1.t })
        // The line on the map in the app is among them.
        let places = route.map(\.coordinate)
        #expect(try store.lines(of: hike).joined().allSatisfy { places.contains($0) })
    }

    @Test func hasNoDriveInItsRouteOrDistance() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(hike)
        let writer = try store.writer(for: hike)
        func add(_ t: Int, _ east: Double, _ speed: Double) {
            let place = at(east, 0)
            writer.append(
                RawFormat.GPSLine(ts: Double(t), lat: place.latitude, lon: place.longitude, hacc: 5, spd: speed))
        }
        // 600 m on foot, 6 km by car, and 600 m on foot again.
        for t in 0...400 { add(t, 1.5 * Double(t), 1.5) }
        for t in 1...400 { add(400 + t, 600 + 15 * Double(t), 15) }
        for t in 1...400 { add(800 + t, 6600 + 1.5 * Double(t), 1.5) }
        #expect(writer.flushAndWait())
        try store.close(hike)
        hike = try #require(store.saved(hike.id))
        let distance = try #require(hike.distance)
        #expect(distance < 1300)
        let workout = try #require(try store.workout(of: hike))
        #expect(abs(workout.stretches.reduce(0) { $0 + $1.distance } - distance) < 0.001)
        let drive = at(700, 0).longitude...at(6500, 0).longitude
        #expect(!workout.route.contains { drive.contains($0.longitude) })
        #expect(workout.route.count > 700)
    }

    /// The app was closed for twenty minutes, and the hike went on.
    @Test func aHikeWithAHoleInItIsStillOne() throws {
        let hike = try saveHike(in: store, startedAt: 0, walked: [0...600, 1800...2400], hasBreaks: false)
        let workout = try #require(try store.workout(of: hike))
        #expect(workout.breaks.isEmpty)
        #expect(abs(workout.stretches.reduce(0) { $0 + $1.distance } - hike.distance!) < 0.001)
        #expect(!workout.route.contains { (601..<1800).contains($0.t) })
    }

    @Test func withoutFixesItHasNoRouteAndNoDistance() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 100)
        (hike.endedAt, hike.distance) = (4000, 0)
        try store.save(hike)
        let workout = try #require(try store.workout(of: hike))
        #expect(workout.route.isEmpty && workout.stretches.isEmpty && workout.end == 4000)
        // The distance is known, but the fixes are lost.
        hike.distance = 2000
        #expect(try store.workout(of: hike)?.stretches == [.init(from: 100, to: 4000, distance: 2000)])
    }

    @Test func leavesOutWhatIsNoFinishedHike() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 1000)
        func isLeftOut(_ end: Double?, _ distance: Double?) throws -> Bool {
            (hike.endedAt, hike.distance) = (end, distance)
            return try !hike.isForHealth && store.workout(of: hike) == nil
        }
        #expect(try isLeftOut(nil, nil))
        #expect(try isLeftOut(1599, 99))
        #expect(try !isLeftOut(1600, 99))
        #expect(try !isLeftOut(1599, 100))
        // The clock was set back during the hike.
        #expect(try isLeftOut(900, 5000))
    }

    @Test func aClockSetBackLeavesTheTimesInOrder() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 1000)
        hike.pause(at: 900)
        hike.goOn(at: 1200)
        hike.pause(at: 1100)
        hike.goOn(at: 1300)
        hike.pause(at: 5000)
        (hike.endedAt, hike.distance) = (3000, 700)
        try store.save(hike)
        let breaks = try #require(try store.workout(of: hike)).breaks
        #expect(breaks == [.init(from: 1000, to: 1200), .init(from: 1200, to: 1300)])
    }

    @Test func aBreakThatNeverEndedEndsWithTheHike() throws {
        var hike = HikeRecording(hike: testHike(), startedAt: 0)
        hike.pause(at: 2000)
        (hike.endedAt, hike.distance) = (3000, 700)
        try store.save(hike)
        #expect(try store.workout(of: hike)?.breaks == [.init(from: 2000, to: 3000)])
        #expect(hike.duration(at: 3000) == 2000)
    }

    /// A long day: about 14 hours with a fix a second.
    @Test func aDayOfFixesIsQuickEnough() throws {
        let hike = try saveHike(in: store, startedAt: 0, walked: [0...50_000])
        let began = Date.now
        let workout = try #require(try store.workout(of: hike))
        #expect(workout.route.count > 49_000)
        #expect(Date.now.timeIntervalSince(began) < 60)
    }
}

/// How hikes get into Apple Health: each once, whatever goes wrong.
struct HealthSaverTests {
    private let store: HikeStore
    private let health = Health()
    private let saver: HealthSaver
    init() throws {
        store = HikeStore(root: try temporaryFolder())
        saver = HealthSaver(store: store, library: health)
    }

    @Test func savesEachHikeOnce() async throws {
        let first = try saveHike(in: store, startedAt: 0)
        let second = try saveHike(in: store, startedAt: 10_000)
        let progress = Seen()
        let result = await saver.saveWaiting(since: 0) { await progress.add($0) }
        #expect(result == .init(saved: 2, left: 0))
        #expect(await progress.all == [.init(done: 1, all: 2), .init(done: 2, all: 2)])
        // Oldest first.
        #expect(await health.saves == [first.id, second.id])
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.saves.count == 2)
        for hike in [first, second] {
            let noted = try #require(store.saved(hike.id)?.healthWorkout)
            #expect(await health.workouts[hike.id] == noted)
        }
    }

    /// Such as the button and the end of a hike at the same time.
    @Test func manyRoundsAtOnceSaveNothingTwice() async throws {
        for start in 0..<3 { _ = try saveHike(in: store, startedAt: Double(start) * 10_000) }
        let (saver, health) = (saver, health)
        let saved = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 { group.addTask { await saver.saveWaiting(since: 0).saved } }
            return await group.reduce(0, +)
        }
        #expect(saved == 3)
        #expect(await health.saves.count == 3)
    }

    /// The watch saves its own workout, with the heart rate.
    @Test func neverSavesAHikeThatHasAWorkout() async throws {
        var hike = try saveHike(in: store, startedAt: 0)
        let own = UUID()
        hike.healthWorkout = own
        try store.save(hike)
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.saves.isEmpty)
        #expect(store.saved(hike.id)?.healthWorkout == own)
    }

    @Test func onlySavesHikesFromWhenItWasTurnedOn() async throws {
        let old = try saveHike(in: store, startedAt: 0)
        let new = try saveHike(in: store, startedAt: 10_000)
        #expect(await saver.saveWaiting(since: 5000).saved == 1)
        #expect(await health.saves == [new.id])
        #expect(store.saved(old.id)?.healthWorkout == nil)
    }

    @Test func leavesOutTinyAndRunningHikes() async throws {
        _ = try saveHike(in: store, startedAt: 0, walked: [0...60])
        try store.save(HikeRecording(hike: testHike(), startedAt: 500))
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.saves.isEmpty)
    }

    /// The app was closed after Apple Health had the hike, and before that was noted.
    @Test func findsAHikeThatIsAlreadyThere() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let there = UUID()
        await health.put(there, for: hike.id)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 1, left: 0))
        #expect(await health.saves.isEmpty)
        #expect(store.saved(hike.id)?.healthWorkout == there)
    }

    @Test(arguments: [HealthObstacle.locked, .notAllowed]) func triesAgainLater(obstacle: HealthObstacle) async throws {
        let hikes = [try saveHike(in: store, startedAt: 0), try saveHike(in: store, startedAt: 10_000)]
        await health.fail(with: obstacle)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 0, left: 2))
        // Safe in the app, as it was.
        #expect(store.all() == hikes.reversed())
        await health.fail(with: nil)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 2, left: 0))
        #expect(await health.saves.count == 2)
    }

    @Test func oneThatFailsDoesNotStopTheOthers() async throws {
        let bad = try saveHike(in: store, startedAt: 0)
        let good = try saveHike(in: store, startedAt: 10_000)
        await health.refuse(bad.id)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 1, left: 1))
        #expect(await health.saves == [good.id])
        #expect(store.saved(bad.id)?.healthWorkout == nil)
    }

    /// Saved while the phone was locked, Apple Health doesn't say as what.
    @Test func oneSavedOnALockedPhoneIsFoundLater() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        await health.hideNext()
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 0, left: 1))
        #expect(store.saved(hike.id)?.healthWorkout == nil)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 1, left: 0))
        #expect(await health.saves == [hike.id])
    }

    @Test func aHikeDeletedMeanwhileDoesNotComeBack() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let store = store
        await health.duringSave { try? store.delete(hike) }
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(store.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.folder(of: hike).path))
        // Nor does it stay in Apple Health.
        #expect(await health.workouts.isEmpty)
    }

    /// The switch goes off while the phone still looks whether the hike is there.
    @Test func beginsNoSaveAfterItIsTurnedOff() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let saver = saver
        await health.duringLookup { await saver.stop() }
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 0, left: 1))
        #expect(await health.saves.isEmpty)
        #expect(store.saved(hike.id)?.healthWorkout == nil)
    }

    @Test func leavesAHikeToTheWatchThatWasFasterThanTheLookup() async throws {
        var hike = try saveHike(in: store, startedAt: 0)
        hike.healthWorkout = UUID()
        let (store, saved) = (store, hike)
        await health.duringLookup { try? store.save(saved) }
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.saves.isEmpty)
        #expect(store.all() == [saved])
    }

    @Test func keepsTheWorkoutOfTheWatchThatWasFasterThanTheSave() async throws {
        var hike = try saveHike(in: store, startedAt: 0)
        hike.healthWorkout = UUID()
        let (store, saved) = (store, hike)
        await health.duringSave { try? store.save(saved) }
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(store.all() == [saved])
        // Its own is gone again.
        #expect(await health.saves == [hike.id])
        #expect(await health.workouts.isEmpty)
        #expect(store.unsettledInHealth.isEmpty)
    }

    /// The hike came without its workout, and the phone has saved one by the time that of the watch comes. It doesn't
    /// matter whether the phone gets to see that one.
    @Test(arguments: [true, false]) func removesItsOwnWhenTheWatchHasSavedItToo(seesTheOther: Bool) async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        #expect(await saver.saveWaiting(since: 0).saved == 1)
        let own = try #require(store.saved(hike.id)?.healthWorkout)
        let watch = UUID()
        if seesTheOther { await health.put(watch, for: hike.id) }
        #expect(try store.note(workoutOfWatch: watch, of: hike.id))
        // The phone is locked, and the switch is off by the time it isn't.
        await health.fail(with: .locked)
        _ = await saver.saveWaiting(since: 0)
        #expect(await health.all.contains(own))
        await health.fail(with: nil)
        #expect(await saver.saveWaiting(since: nil) == .init())
        #expect(await health.all == (seesTheOther ? [watch] : []))
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.saves == [hike.id])
        #expect(store.saved(hike.id)?.healthWorkout == watch && store.saved(hike.id)?.isWorkoutOfWatch == true)
        #expect(store.unsettledInHealth.isEmpty)
    }

    /// Deleted only in TrailGood, before the phone could remove its own workout. That of the watch was to stay.
    @Test(arguments: [true, false]) func keepsTheWorkoutOfTheWatchOfADeletedHike(isWhileSaving: Bool) async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let (store, watch) = (store, UUID())
        if isWhileSaving {
            // The app is closed in the middle of it.
            #expect(try store.startSavingInHealth(hike.id) != nil)
            await health.put(UUID(), for: hike.id)
        } else {
            #expect(await saver.saveWaiting(since: 0).saved == 1)
        }
        await health.put(watch, for: hike.id)
        #expect(try store.note(workoutOfWatch: watch, of: hike.id))
        try store.delete(hike)
        #expect(await health.all.count == 2)
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.all == [watch])
        #expect(store.unsettledInHealth.isEmpty)
    }

    /// The workout of the watch comes in two writes, and nothing may look at the hike between them.
    @Test func removesNothingWhileTheWorkoutOfTheWatchComes() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        #expect(await saver.saveWaiting(since: 0).saved == 1)
        let (own, watch) = (try #require(store.saved(hike.id)?.healthWorkout), UUID())
        await health.put(watch, for: hike.id)
        // The mark is written, and then the storage is full. A file takes two steps.
        var full = store
        let steps = Mutex(0)
        full.disk.willChange = {
            if steps.withLock({
                $0 += 1; return $0
            }) > 2 {
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }
        #expect(throws: CocoaError.self) { try full.note(workoutOfWatch: watch, of: hike.id) }
        #expect(store.unsettledInHealth == [hike.id] && store.saved(hike.id)?.healthWorkout == own)
        _ = await saver.saveWaiting(since: 0)
        #expect(await health.all == [own, watch])
        // The watch sends it again.
        #expect(try store.note(workoutOfWatch: watch, of: hike.id))
        _ = await saver.saveWaiting(since: 0)
        #expect(await health.all == [watch])
        #expect(store.unsettledInHealth.isEmpty)
    }

    /// The workout of the watch comes while the phone removes its own, as the hiker wanted the hike gone everywhere, or only
    /// in TrailGood.
    @Test(arguments: [true, false]) func deletesWhatTheHikerWanted(alsoFromHealth: Bool) async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        #expect(await saver.saveWaiting(since: 0).saved == 1)
        let asked = try #require(store.saved(hike.id))
        let (own, watch) = (try #require(asked.healthWorkout), UUID())
        if alsoFromHealth { #expect(try await saver.remove(own)) }
        await health.put(watch, for: hike.id)
        #expect(try store.note(workoutOfWatch: watch, of: hike.id))
        try store.delete(asked, alsoFromHealth: alsoFromHealth)
        _ = await saver.saveWaiting(since: 0)
        #expect(await health.all == (alsoFromHealth ? [] : [watch]))
        #expect(store.all().isEmpty && store.unsettledInHealth.isEmpty)
    }

    /// The hiker deletes it everywhere while the phone is cleaning up after the workout of the watch.
    @Test func removesWhatIsDeletedDuringACleanUp() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        #expect(await saver.saveWaiting(since: 0).saved == 1)
        let (store, asked) = (store, try #require(store.saved(hike.id)))
        let watch = UUID()
        await health.put(watch, for: hike.id)
        #expect(try store.note(workoutOfWatch: watch, of: hike.id))
        await health.duringLookup { try? store.delete(asked, alsoFromHealth: true) }
        _ = await saver.saveWaiting(since: 0)
        #expect(store.unsettledInHealth == [hike.id] && store.all().isEmpty)
        await health.duringLookup {}
        _ = await saver.saveWaiting(since: 0)
        #expect(await health.all.isEmpty)
        #expect(store.unsettledInHealth.isEmpty)
    }

    @Test func startsNoSaveOfAHikeThatTheWatchHasSaved() throws {
        let hike = try saveHike(in: store, startedAt: 0)
        #expect(try store.note(workoutOfWatch: UUID(), of: hike.id))
        #expect(try store.startSavingInHealth(hike.id) == nil)
        #expect(store.unsettledInHealth.isEmpty)
    }

    /// Its workout comes at any moment while the phone saves its own.
    @Test func endsWithTheWorkoutOfTheWatchWheneverItComes() async throws {
        for moment in 0..<4 {
            let (store, health) = (HikeStore(root: try temporaryFolder()), Health())
            let saver = HealthSaver(store: store, library: health)
            let hike = try saveHike(in: store, startedAt: 0)
            let watch = UUID()
            let come: @Sendable () -> Void = { try? store.note(workoutOfWatch: watch, of: hike.id) }
            switch moment {
            case 0: come()
            case 1: await health.duringLookup(come)
            case 2: await health.duringSave(come)
            default: _ = await saver.saveWaiting(since: 0) { _ in come() }
            }
            for _ in 0..<2 { _ = await saver.saveWaiting(since: 0) }
            #expect(await health.all.isEmpty, "\(moment)")
            #expect(store.saved(hike.id)?.healthWorkout == watch)
            #expect(store.unsettledInHealth.isEmpty)
        }
    }

    /// The watch was cut off before it could note its workout, so the hike came without. The phone may see it.
    @Test func takesTheWorkoutOfTheWatchThatItFinds() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let watch = UUID()
        await health.put(watch, for: hike.id)
        #expect(await saver.saveWaiting(since: 0).saved == 1)
        #expect(store.saved(hike.id)?.healthWorkout == watch)
        #expect(await health.saves.isEmpty)
    }

    /// Deleted during the save, which a locked phone finishes without telling as what.
    @Test func removesADeletedHikeOnceThePhoneIsUnlocked() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        let store = store
        await health.duringSave { try? store.delete(hike) }
        await health.hideNext()
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 0, left: 1))
        #expect(await health.workouts.count == 1)
        #expect(store.unsettledInHealth == [hike.id] && store.all().isEmpty)

        // The app was started again, and the switch is off by now.
        let saver = HealthSaver(store: store, library: health)
        await health.fail(with: .locked)
        #expect(await saver.saveWaiting(since: nil) == .init())
        #expect(store.unsettledInHealth == [hike.id])
        await health.fail(with: nil)
        #expect(await saver.saveWaiting(since: nil) == .init())
        #expect(await health.workouts.isEmpty)
        #expect(store.unsettledInHealth.isEmpty)
    }

    @Test func removesNothingOfAHikeThatIsStillThere() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        await health.hideNext()
        _ = await saver.saveWaiting(since: 0)
        _ = await saver.saveWaiting(since: nil)
        // Not deleted, but it can't be read.
        let file = store.folder(of: hike).appending(path: "hike.json")
        let info = try Data(contentsOf: file)
        try Data("?".utf8).write(to: file)
        _ = await saver.saveWaiting(since: nil)
        #expect(await health.workouts.count == 1)
        try info.write(to: file)
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 1, left: 0))
        #expect(store.unsettledInHealth.isEmpty)
    }

    // MARK: Deleting all

    @Test func deletesAllHereAndThere() async throws {
        for start in 0..<3 { _ = try saveHike(in: store, startedAt: Double(start) * 10_000) }
        _ = await saver.saveWaiting(since: 0)
        // One that was never there, and one that somebody has deleted there.
        let new = try saveHike(in: store, startedAt: 90_000)
        await health.put(UUID(), for: UUID())
        let lost = try #require(store.all().last?.healthWorkout)
        _ = try await saver.remove(lost)
        let result = await saver.deleteAll(alsoFromHealth: true)
        #expect(result.gone.count == 4 && result.gone.contains(new.id) && result.left.isEmpty)
        #expect(result.leftForHealth.isEmpty && result.maybeInHealth == 1)
        // What isn't from these hikes stays.
        #expect(store.all().isEmpty)
        #expect(await health.all.count == 1)
    }

    /// One that the watch hands over while Apple Health is still busy with the others was never on the list to delete.
    @Test func aHikeThatComesWhileAllAreDeletedStays() async throws {
        let old = try saveHike(in: store, startedAt: 0)
        _ = await saver.saveWaiting(since: 0)
        await health.duringRemoval { [store] in
            guard let new = try? saveHike(in: store, startedAt: 10_000) else { return }
            try? store.note(workoutOfWatch: UUID(), of: new.id)
        }
        let result = await saver.deleteAll(alsoFromHealth: true)
        #expect(result == DeletedHikes(gone: [old.id]))
        #expect(store.all().count == 1 && store.all().first?.healthWorkout != nil)
    }

    @Test func deletingOnlyHereLeavesAppleHealthAlone() async throws {
        _ = try saveHike(in: store, startedAt: 0)
        _ = await saver.saveWaiting(since: 0)
        #expect(await saver.deleteAll(alsoFromHealth: false).gone.count == 1)
        #expect(await saver.saveWaiting(since: 0) == .init())
        #expect(await health.all.count == 1)
    }

    /// Once it is deleted here nobody could try that again. One that the watch saved may never work.
    @Test func whatCannotBeRemovedThereStaysHere() async throws {
        let own = try saveHike(in: store, startedAt: 0)
        _ = await saver.saveWaiting(since: 0)
        let ofWatch = try saveHike(in: store, startedAt: 10_000)
        try store.note(workoutOfWatch: UUID(), of: ofWatch.id)
        await health.fail(with: .notAllowed)
        let result = await saver.deleteAll(alsoFromHealth: true)
        #expect(result == DeletedHikes(gone: [ofWatch.id], leftForHealth: [own.id], maybeInHealth: 1))
        #expect(store.all().map(\.id) == [own.id])
    }

    @Test func stopsWhenTurnedOff() async throws {
        for start in 0..<3 { _ = try saveHike(in: store, startedAt: Double(start) * 10_000) }
        let saver = saver
        #expect(await saver.saveWaiting(since: 0) { _ in await saver.stop() } == .init(saved: 1, left: 2))
        #expect(await saver.saveWaiting(since: 0) == .init(saved: 2, left: 0))
    }

    @Test func removes() async throws {
        let hike = try saveHike(in: store, startedAt: 0)
        _ = await saver.saveWaiting(since: 0)
        let workout = try #require(store.saved(hike.id)?.healthWorkout)
        #expect(try await saver.remove(workout))
        #expect(try await !saver.remove(workout))
    }
}

struct HealthFieldTests {
    @Test func readsHikesFromBeforeAppleHealth() throws {
        let json =
            #"{"id":"6F1D9A60-0000-4000-8000-000000000000","hikeID":"a","hikeName":"A","startedAt":5,"endedAt":65,"distance":7,"pauses":[{"from":10,"to":20}]}"#
        let recording = try JSONDecoder().decode(HikeRecording.self, from: Data(json.utf8))
        #expect(recording.healthWorkout == nil && recording.distance == 7 && recording.duration(at: 0) == 50)
        // And it stays out of the file until there is one, so an older app reads it too.
        #expect(!String(decoding: try JSONEncoder().encode(recording), as: UTF8.self).contains("health"))
    }

    @Test func keepsTheWorkout() throws {
        let store = HikeStore(root: try temporaryFolder())
        var hike = try saveHike(in: store, startedAt: 0)
        let workout = UUID()
        #expect(try store.note(healthWorkout: workout, of: hike.id))
        hike.healthWorkout = workout
        #expect(store.all() == [hike])
        // The first one stays.
        #expect(try !store.note(healthWorkout: UUID(), of: hike.id))
        #expect(try store.note(healthWorkout: workout, of: hike.id))
        #expect(store.all() == [hike])
        // Nothing of it in a file for others.
        let xml = HikeGPX.string(name: hike.hikeName, fixes: try store.track(of: hike))
        #expect(!xml.contains(workout.uuidString) && !xml.contains(hike.id.uuidString))
    }
}

/// A hike east at 1 m/s, a fix a second. Between two walks is a break, or with `hasBreaks` false only a hole.
@discardableResult
private func saveHike(
    in store: HikeStore, startedAt start: Double, walked: [ClosedRange<Int>] = [0...700], roughAt: Set<Int> = [],
    hasBreaks: Bool = true
) throws -> HikeRecording {
    var hike = HikeRecording(hike: testHike(), startedAt: start)
    try store.save(hike)
    let writer = try store.writer(for: hike)
    var east = 0.0
    for (index, times) in walked.enumerated() {
        if index > 0, hasBreaks {
            hike.pause(at: start + Double(walked[index - 1].upperBound))
            hike.goOn(at: start + Double(times.lowerBound))
        }
        for t in times {
            let place = at(east, 0)
            writer.append(
                RawFormat.GPSLine(
                    ts: start + Double(t), lat: place.latitude, lon: place.longitude, alt: 180,
                    hacc: roughAt.contains(t) ? 90 : 5, vacc: 5, spd: 1))
            east += 1
        }
    }
    #expect(writer.flushAndWait())
    try store.save(hike)
    try store.close(hike)
    return try #require(store.saved(hike.id))
}

private actor Seen {
    var all: [HealthSaver.Progress] = []
    func add(_ progress: HealthSaver.Progress) { all.append(progress) }
}

/// Stands in for Apple Health.
private actor Health: HealthLibrary {
    struct Refusal: Error {}
    private var there: [(hike: HikeRecording.ID, workout: UUID)] = []
    var workouts: [HikeRecording.ID: UUID] { Dictionary(there.map { ($0.hike, $0.workout) }) { first, _ in first } }
    var all: Set<UUID> { Set(there.map(\.workout)) }
    private(set) var saves: [HikeRecording.ID] = []
    private var obstacle: HealthObstacle?
    private var refused: HikeRecording.ID?
    private var hides = false
    private var meanwhile: (@Sendable () -> Void)?
    private var whileLooking: (@Sendable () async -> Void)?
    private var whileRemoving: (@Sendable () -> Void)?

    func put(_ workout: UUID, for hike: HikeRecording.ID) { there.append((hike, workout)) }
    func fail(with obstacle: HealthObstacle?) { self.obstacle = obstacle }
    func refuse(_ hike: HikeRecording.ID) { refused = hike }
    func hideNext() { hides = true }
    func duringSave(_ action: @escaping @Sendable () -> Void) { meanwhile = action }
    func duringRemoval(_ action: @escaping @Sendable () -> Void) { whileRemoving = action }
    func duringLookup(_ action: @escaping @Sendable () async -> Void) { whileLooking = action }

    func workouts(of hike: HikeRecording.ID) async throws -> [UUID] {
        if let obstacle { throw obstacle }
        let found = there.filter { $0.hike == hike }.map(\.workout)
        await whileLooking?()
        return found
    }

    func save(_ workout: HikeWorkout) async throws -> UUID? {
        if let obstacle { throw obstacle }
        if workout.id == refused { throw Refusal() }
        // Long enough for another round to come in between.
        try await Task.sleep(for: .milliseconds(5))
        meanwhile?()
        let id = UUID()
        there.append((workout.id, id))
        saves.append(workout.id)
        defer { hides = false }
        return hides ? nil : id
    }

    func remove(_ workout: UUID) async throws -> Bool {
        if let obstacle { throw obstacle }
        guard all.contains(workout) else { return false }
        whileRemoving?()
        there.removeAll { $0.workout == workout }
        return true
    }
}
