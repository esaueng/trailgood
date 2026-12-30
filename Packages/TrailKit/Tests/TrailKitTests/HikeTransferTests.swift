import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// A finished hike goes from the watch to the phone, without WatchConnectivity.
struct HikeTransferTests {
    private let watch: HikeStore
    private let phone: HikeStore

    init() throws {
        watch = HikeStore(root: try temporaryFolder())
        phone = HikeStore(root: try temporaryFolder())
    }

    private func finishedHike() throws -> HikeRecording {
        var recording = HikeRecording(hike: testHike(), startedAt: 0)
        try watch.save(recording)
        let writer = try watch.writer(for: recording)
        for t in 0...300 {
            let place = at(Double(t), 0)
            writer.append(
                RawFormat.GPSLine(ts: Double(t), lat: place.latitude, lon: place.longitude, alt: 180, hacc: 5, spd: 1))
            if t % 15 == 0 { writer.flushAndWait() }
        }
        #expect(writer.flushAndWait())
        recording.pause(at: 301)
        recording.goOn(at: 400)
        recording.endedAt = 420
        recording.distance = 300
        recording.healthWorkout = UUID()
        try watch.save(recording)
        return recording
    }

    /// As WatchConnectivity does it: through a file.
    private func send(_ recording: HikeRecording) throws -> HikeParcel {
        let file = try temporaryFolder().appending(path: "hike")
        try watch.parcel(of: recording).write(to: file)
        return try HikeParcel(contentsOf: file)
    }

    @Test func arrivesWhole() throws {
        let recording = try finishedHike()
        try phone.receive(try send(recording))
        #expect(phone.all() == [recording])
        #expect(try phone.fixes(of: recording) == watch.fixes(of: recording))
        let graph = TrailGraph(hike: testHike())
        let (there, here) = (
            try watch.tracker(of: recording, on: graph), try phone.tracker(of: recording, on: graph)
        )
        #expect(there.distance == here.distance && there.path == here.path && here.distance > 250)
    }

    @Test func arrivingTwiceIsOneHike() throws {
        let recording = try finishedHike()
        let parcel = try send(recording)
        try phone.receive(parcel)
        try phone.receive(parcel)
        #expect(phone.all() == [recording])
        #expect(phone.unsettledInHealth.isEmpty)
    }

    /// The storage is full, or the phone is cut off, at every single change to the disk in turn.
    @Test(arguments: [true, false]) func aHikeIsOnlyTakenWhole(isDeletedInBetween: Bool) throws {
        let recording = try finishedHike()
        let parcel = try send(recording)
        var failures = 0
        while true {
            var phone = HikeStore(root: try temporaryFolder())
            let full = PowerCut(after: failures, POSIXError(.ENOSPC))
            phone.disk = full.disk
            let isTaken = (try? phone.receive(parcel)) != nil
            // Only with this answer may the watch delete it.
            #expect(isTaken == !full.hasCome)
            phone.disk = Disk()
            if isTaken {
                #expect(phone.all() == [recording])
                #expect(try phone.fixes(of: recording).count == 301)
                break
            }
            // Whatever the hiker sees and deletes meanwhile doesn't come back.
            let isDeleted = isDeletedInBetween && !phone.all().isEmpty
            if isDeleted { try phone.delete(recording) }
            try phone.receive(parcel)
            #expect(phone.all() == (isDeleted ? [] : [recording]))
            if !isDeleted {
                #expect(try phone.fixes(of: recording).count == 301)
                try phone.delete(recording)
            }
            try phone.receive(parcel)
            #expect(phone.all().isEmpty)
            failures += 1
        }
        // The fixes, the receipt and the hike: each written and then renamed.
        #expect(failures >= 6)
    }

    /// Without this the next hike would replace all of them, and every deleted one could come back.
    @Test func receiptsThatCanNotBeReadAreKept() throws {
        let first = try finishedHike()
        try phone.receive(try send(first))
        try phone.delete(first)
        let receipts = phone.root.appending(path: "received.json")
        let parcel = try send(try finishedHike())
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: receipts.path)
        #expect(throws: (any Error).self) { try phone.receive(parcel) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: receipts.path)
        try phone.receive(parcel)
        try phone.receive(try send(first))
        #expect(phone.all() == [parcel.recording])
    }

    /// One that can't be read isn't here.
    @Test func aDamagedHikeIsReplacedByTheOneFromTheWatch() throws {
        let recording = try finishedHike()
        let parcel = try send(recording)
        try phone.receive(parcel)
        try Data("?".utf8).write(to: phone.folder(of: recording).appending(path: "hike.json"))
        try phone.receive(parcel)
        #expect(phone.all() == [recording])
    }

    /// The watch was cut off before its workout was saved, and sent the hike without it.
    @Test func aWorkoutThatComesLaterIsTakenOver() throws {
        let whole = try finishedHike()
        var early = whole
        early.healthWorkout = nil
        try watch.save(early)
        try phone.receive(try send(early))
        // The answer to that is not about the hike as the watch has it now.
        let workout = UUID()
        #expect(try watch.note(workoutOfWatch: workout, of: whole.id))
        let late = try #require(watch.saved(whole.id))
        #expect(late.isWorkoutOfWatch == true && watch.unsettledInHealth.isEmpty)
        #expect(!HikeOutbox.isDone(late, saved: nil) && HikeOutbox.isDone(late, saved: workout))
        #expect(HikeOutbox.isDone(early, saved: nil))
        // It went on after that was sent.
        let end = try #require(early.endedAt)
        #expect(HikeOutbox.isDone(early, saved: nil, endedAt: end))
        #expect(!HikeOutbox.isDone(early, saved: nil, endedAt: end - 600))
        try phone.receive(try send(late))
        #expect(phone.all() == [late])
        #expect(try phone.fixes(of: late).count == 301)
    }

    @Test func aWorkoutOfADeletedHikeDoesNotBringItBack() throws {
        let recording = try finishedHike()
        try watch.delete(recording)
        #expect(try !watch.note(workoutOfWatch: UUID(), of: recording.id))
        #expect(!FileManager.default.fileExists(atPath: watch.folder(of: recording).path))
        #expect(watch.unsettledInHealth.isEmpty)
    }

    /// The hike goes on, or has just ended without its workout.
    @Test func aHikeWaitsForItsWorkoutButNotForever() {
        var recording = HikeRecording(hike: testHike(), startedAt: 0)
        #expect(HikeOutbox.waitsForWorkout(recording, now: 10) == nil && !HikeOutbox.isDone(recording, saved: nil))
        recording.endedAt = 1000
        #expect(HikeOutbox.waitsForWorkout(recording, now: 1010) == 4600)
        #expect(HikeOutbox.waitsForWorkout(recording, now: 4600) == nil)
        // The clock was set back by a day.
        #expect(HikeOutbox.waitsForWorkout(recording, now: 1000 - 86400) == nil)
        recording.healthWorkout = UUID()
        #expect(HikeOutbox.waitsForWorkout(recording, now: 1010) == nil)
        // Only that one waits.
        let (a, b) = (UUID(), UUID())
        #expect(
            HikeOutbox.plan(kept: [a, b], held: [a: 4600], onTheWay: [], sent: [:], now: 1010)
                == .init(send: [b], next: 4600))
    }

    @Test func aHikeDeletedOnThePhoneDoesNotComeBack() throws {
        let recording = try finishedHike()
        let parcel = try send(recording)
        try phone.receive(parcel)
        try phone.delete(recording)
        try phone.receive(parcel)
        #expect(phone.all().isEmpty)
        // Another one still arrives.
        let next = try finishedHike()
        try phone.receive(try send(next))
        #expect(phone.all() == [next])
    }

    /// The phone was cut off while saving the fixes, before the hike was on the list.
    @Test func aHikeSavedHalfwayArrivesAgain() throws {
        let recording = try finishedHike()
        let folder = phone.folder(of: recording)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([0x1F]).write(to: folder.appending(path: "gps.ndjson.gz"))
        #expect(phone.all().isEmpty)
        try phone.receive(try send(recording))
        #expect(phone.all() == [recording])
        #expect(try phone.fixes(of: recording).count == 301)
    }

    @Test func aHikeWithoutOneFixArrivesToo() throws {
        var recording = HikeRecording(hike: testHike(), startedAt: 0)
        recording.endedAt = 700
        try watch.save(recording)
        try phone.receive(try send(recording))
        #expect(phone.all() == [recording])
        #expect(try phone.fixes(of: recording).isEmpty)
    }

    @Test func aDamagedFileIsNotTaken() throws {
        let file = try temporaryFolder().appending(path: "hike")
        try watch.parcel(of: try finishedHike()).write(to: file)
        try Data(contentsOf: file).dropLast(100).write(to: file)
        #expect(throws: (any Error).self) { try HikeParcel(contentsOf: file) }
    }

    @Test func aHikeIsSentUntilThePhoneHasIt() {
        let (a, b) = (UUID(), UUID())
        // Just ended.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sent: [:], now: 0) == .init(send: [a]))
        // On its way for hours, with the phone in the car: the system keeps at it, so no second one yet, and the app need
        // not wake for it.
        let sent = [a: HikeOutbox.Sent("1", at: 0, after: nil)]
        #expect(HikeOutbox.plan(kept: [a, b], onTheWay: [a], sent: sent, now: 3000) == .init(send: [b]))
        // It arrived, but no answer came yet.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sent: sent, now: 3000) == .init(next: 3600))
        // It got stuck, or the answer got lost.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [a], sent: sent, now: 4000) == .init(send: [a], cancel: [a]))
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sent: sent, now: 4000) == .init(send: [a]))
        // The clock was set back.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sent: sent, now: -9000) == .init(send: [a]))
        // The phone has it, so the watch no longer does, and nothing wakes the app any more.
        #expect(HikeOutbox.plan(kept: [], onTheWay: [a], sent: sent, now: 4000) == .init())
    }

    /// Right away the first time, and then ever more rarely, however often it fails.
    @Test func aHikeThatCanNotBeSentIsTriedAgainMoreAndMoreRarely() {
        let a = UUID()
        var sent: HikeOutbox.Sent?
        var now = 0.0
        var waits: [Double] = []
        func plan(isNear: Bool = false) -> HikeOutbox.Plan {
            HikeOutbox.plan(kept: [a], onTheWay: [], sent: sent.map { [a: $0] } ?? [:], isNear: isNear, now: now)
        }
        for file in 0..<6 {
            #expect(plan().send == [a])
            sent = HikeOutbox.Sent("\(file)", at: now, after: sent)
            sent?.fail("\(file)", at: now)
            // Told twice, and an old one that fails late, count for nothing.
            sent?.fail("\(file)", at: now + 5)
            sent?.fail("old", at: now + 5)
            let next = plan().next ?? now
            if next > now {
                #expect(plan().send.isEmpty)
                // With the phone near it doesn't take that long, but never less than a minute.
                now += 59
                #expect(plan(isNear: true).send.isEmpty)
                now += 1
                #expect(plan(isNear: true).send == [a])
                now -= 60
            }
            waits.append(next - now)
            now = next
        }
        #expect(waits == [0, 60, 300, 3600, 3600, 3600])
    }

    @Test func hikesFromBeforeHealthStillOpen() throws {
        let old = #"{"id":"6F0B7C1E-0000-4000-8000-000000000001","hikeID":"a","hikeName":"A","startedAt":0}"#
        #expect(try JSONDecoder().decode(HikeRecording.self, from: Data(old.utf8)).healthWorkout == nil)
    }
}
