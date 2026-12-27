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
        // What the phone has added since stays.
        var changed = recording
        changed.healthWorkout = UUID()
        try phone.save(changed)
        try phone.receive(parcel)
        #expect(phone.all() == [changed])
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
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sentAt: [:], now: 0) == .init(send: [a]))
        // On its way for hours, with the phone in the car: the system keeps at it, so no second one yet.
        #expect(HikeOutbox.plan(kept: [a, b], onTheWay: [a], sentAt: [a: 0], now: 3000) == .init(send: [b]))
        // It got stuck, or the answer got lost.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [a], sentAt: [a: 0], now: 4000) == .init(send: [a], cancel: [a]))
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sentAt: [a: 0], now: 4000) == .init(send: [a]))
        // The clock was set back.
        #expect(HikeOutbox.plan(kept: [a], onTheWay: [], sentAt: [a: 9000], now: 0) == .init(send: [a]))
        // The phone has it, so the watch no longer does.
        #expect(HikeOutbox.plan(kept: [], onTheWay: [a], sentAt: [a: 0], now: 4000) == .init())
    }

    @Test func hikesFromBeforeHealthStillOpen() throws {
        let old = #"{"id":"6F0B7C1E-0000-4000-8000-000000000001","hikeID":"a","hikeName":"A","startedAt":0,"endedAt":9}"#
        #expect(try JSONDecoder().decode(HikeRecording.self, from: Data(old.utf8)).healthWorkout == nil)
    }
}
