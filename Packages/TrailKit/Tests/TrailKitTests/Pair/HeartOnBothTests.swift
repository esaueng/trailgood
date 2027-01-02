import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// The heart rate goes from the watch to an iPhone that shows the hike, and nowhere else.
struct HeartOnBothTests {
    private let hike = testHike([[at(0, 0), at(20_000, 0)]])
    /// No other number of a hike looks like it.
    private static let beats = 173.4375

    private func started(on side: HikeSide) throws -> TwoDevices {
        let both = TwoDevices()
        try both[side].start(hike, at: both.now)
        both.run(5)
        return both
    }

    /// The watch measures every 5 s, as in a workout.
    private func run(_ seconds: Int, _ both: TwoDevices, beats: Double = Self.beats) {
        for second in 0..<seconds {
            if second.isMultiple(of: 5), let id = both.watch.shown?.recording.id {
                both.watch.pair.measure(.init(beats: beats, at: both.now), of: id)
            }
            both.run(1)
        }
    }

    @Test(arguments: [HikeSide.phone, .watch]) func theIPhoneShowsWhatTheWatchMeasures(recorder: HikeSide) throws {
        let both = try started(on: recorder)
        #expect(both.phone.pair.heart == nil)
        both.phone.pair.isWatched = true
        run(60, both)
        let heart = try #require(both.phone.pair.heart)
        #expect(heart.beats == Self.beats && both.now - heart.at <= 12)
        // Nothing comes any more: what was last measured gets old, and doesn't look new because of the words that go on.
        both.run(61)
        #expect(both.phone.pair.heart?.isCurrent(at: both.now) == false)
        // And there is a new one again.
        run(10, both, beats: 99)
        #expect(both.phone.pair.heart?.beats == 99 && both.phone.pair.heart?.isCurrent(at: both.now) == true)
    }

    @Test(arguments: [HikeSide.phone, .watch]) func nothingIsSentWhileNobodyLooks(recorder: HikeSide) throws {
        let both = try started(on: recorder)
        run(300, both)
        #expect(both.watch.pair.heart != nil && both.phone.pair.heart == nil)
        both.phone.pair.isWatched = true
        run(5, both)
        #expect(both.phone.pair.heart != nil)
        // Put away again. It is forgotten at once, and the place for it stays.
        both.phone.pair.isWatched = false
        #expect(both.phone.pair.heart == nil && both.phone.pair.hasHeart)
        run(300, both, beats: 99)
        #expect(both.phone.pair.heart == nil)
        both.phone.pair.isWatched = true
        run(6, both, beats: 99)
        #expect(both.phone.pair.heart?.beats == 99)
    }

    /// The iPhone goes on saying that somebody looks, also when it has nothing else to say.
    /// In a break no places come that it would answer.
    @Test(arguments: [HikeSide.phone, .watch], [true, false])
    func itComesForAsLongAsSomebodyLooks(recorder: HikeSide, isBreak: Bool) throws {
        let both = try started(on: recorder)
        both.phone.pair.isWatched = true
        // The first one can take a while, as when the watch has just been put on.
        both.run(200)
        if isBreak { both[recorder].press(.pause, at: both.now) }
        for _ in 0..<60 {
            run(10, both)
            #expect(both.phone.pair.heart.map { both.now - $0.at <= 12 } == true)
        }
    }

    /// Without contact the hike is put away on the iPhone. The watch can't know, so it says nothing of it until it has heard anew.
    @Test(arguments: [HikeSide.phone, .watch], [10, 200])
    func afterLostContactTheWatchHearsFirst(recorder: HikeSide, gone: Int) throws {
        let both = try started(on: recorder)
        both.phone.pair.isWatched = true
        run(30, both)
        #expect(both.phone.pair.heart != nil)
        both.isConnected = false
        both.watch.pair.contactChanged()
        run(gone, both)
        both.phone.pair.isWatched = false
        // Back again, and the watch is the first to speak.
        both.watch.pair.contactChanged()
        let id = try #require(both.watch.shown?.recording.id)
        for _ in 0..<20 {
            both.watch.pair.measure(.init(beats: Self.beats, at: both.now), of: id)
            #expect(both.watch.pair.speak(at: both.now, isAsking: true)?.heart == nil)
        }
        both.isConnected = true
        run(60, both)
        #expect(both.phone.pair.heart == nil)
        both.phone.pair.isWatched = true
        run(6, both)
        #expect(both.phone.pair.heart != nil)
    }

    /// A word that waited while the contact was lost and came back doesn't say who looks now. All else in it counts, and one that
    /// is older than the last says nothing at all.
    @Test func aLateWordIsNoLook() throws {
        let both = try started(on: .watch)
        both.phone.pair.isWatched = true
        let id = try #require(both.watch.shown?.recording.id)
        func says() -> HeartRate? {
            both.watch.pair.measure(.init(beats: Self.beats, at: both.now), of: id)
            return both.watch.pair.speak(at: both.now, isAsking: true)?.heart
        }
        let words = (0..<3).compactMap { _ in both.phone.pair.speak(at: both.now, isAsking: true) }
        try #require(words.count == 3)
        both.watch.pair.contactChanged()
        _ = both.watch.pair.hear(words[0], at: both.now, isLate: true)
        #expect(both.watch.pair.isWatchedThere && says() == nil)
        _ = both.watch.pair.hear(words[2], at: both.now)
        #expect(says() != nil)
        _ = both.watch.pair.hear(words[1], at: both.now, isLate: true)
        #expect(says() != nil)
    }

    /// Nobody has told the watch that the contact was lost.
    @Test func anOldLookDoesNotCount() throws {
        let both = try started(on: .watch)
        both.phone.pair.isWatched = true
        run(30, both)
        both.phone.isOn = false
        run(50, both)
        #expect(both.watch.pair.speak(at: both.now, isAsking: true)?.heart == nil)
    }

    /// One that was on its way when the hike was put away.
    @Test(arguments: [HikeSide.phone, .watch]) func oneThatComesTooLateIsNotTaken(recorder: HikeSide) throws {
        let both = try started(on: recorder)
        both.phone.pair.isWatched = true
        run(30, both)
        let id = try #require(both.watch.shown?.recording.id)
        both.watch.pair.measure(.init(beats: 99, at: both.now), of: id)
        let said = both.watch.pair.speak(at: both.now, isAsking: true)
        let word = try #require(said)
        #expect(word.heart?.beats == 99)
        both.phone.pair.isWatched = false
        _ = both.phone.pair.hear(word, at: both.now)
        #expect(both.phone.pair.heart == nil)
    }

    /// What it costs, when the iPhone records and the watch has nothing else to say.
    @Test func howMuchIsSaid() throws {
        let both = try started(on: .phone)
        both.phone.pair.isWatched = true
        both.run(60)
        let before = both.watch.sentWords
        run(3600, both)
        #expect(both.watch.sentWords - before < 1300)
    }

    @Test func onlyTheWatchSaysIt() throws {
        let both = try started(on: .phone)
        let id = try #require(both.phone.shown?.recording.id)
        both.phone.pair.measure(.init(beats: 100, at: both.now), of: id)
        #expect(both.phone.pair.heart == nil)
        (both.phone.pair.isWatched, both.watch.pair.isWatched) = (true, true)
        run(30, both)
        #expect(both.phone.pair.heart != nil)
        // The iPhone never says it again, not even back to the watch.
        #expect(both.phone.pair.speak(at: both.now, isAsking: true)?.heart == nil)
    }

    @Test func itIsGoneWithTheHike() throws {
        let both = try started(on: .watch)
        both.phone.pair.isWatched = true
        let first = try #require(both.watch.shown?.recording.id)
        run(30, both)
        #expect(both.phone.pair.heart != nil)
        both.watch.press(.end, at: both.now)
        both.run(3)
        #expect(!both.phone.isHiking && both.phone.pair.heart == nil && both.watch.pair.heart == nil)
        #expect(!both.phone.pair.hasHeart && !both.watch.pair.hasHeart)
        // One that comes late is of no hike any more, and the next one begins without.
        both.watch.pair.measure(.init(beats: 100, at: both.now), of: first)
        #expect(both.watch.pair.heart == nil)
        try both.watch.start(hike, at: both.now)
        both.watch.pair.measure(.init(beats: 100, at: both.now), of: first)
        both.run(30)
        #expect(both.phone.isHiking && both.phone.pair.heart == nil && both.watch.pair.heart == nil)
    }

    // MARK: Older and newer apps

    private func word(_ heart: HeartRate?) -> HikeWord {
        var word = HikeWord(from: .watch, run: UUID())
        (word.number, word.sentAt, word.heart) = (1, 1000, heart)
        return word
    }

    private func parts(_ data: Data) throws -> [String: Any] {
        try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test func anOlderAppSaysNothingOfIt() throws {
        // What it sends is what this one sends without any: there is no place for it that would have to be filled.
        let data = try word(nil).encoded()
        #expect(try parts(data)["heart"] == nil)
        #expect(try HikeWord(encoded: data).heart == nil)
    }

    /// An older app reads the parts of a word that it knows, as this one does with what it doesn't know yet.
    @Test func whatNobodyKnowsYetChangesNothing() throws {
        var parts = try parts(word(.init(beats: 100, at: 1000)).encoded())
        #expect(parts["heart"] != nil)
        parts["someday"] = ["a": 1]
        let data = try PropertyListSerialization.data(fromPropertyList: parts, format: .binary, options: 0)
        #expect(try HikeWord(encoded: data).heart == .init(beats: 100, at: 1000))
    }

    // MARK: Nothing of it is kept

    /// All that these bytes say, unpacked.
    private func says(_ data: Data) -> Bool {
        let data = (try? Gzip.decompressAvailable(data).data) ?? data
        // As a number in JSON, and in a binary property list.
        let number = withUnsafeBytes(of: Self.beats.bitPattern.bigEndian) { Data($0) }
        return String(decoding: data, as: UTF8.self).lowercased().contains("heart")
            || data.range(of: Data("\(Self.beats)".utf8)) != nil || data.range(of: number) != nil
    }

    private func files(in folder: URL) throws -> [URL] {
        let all = try #require(
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        return try all.compactMap { $0 as? URL }.filter {
            try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }

    /// A whole hike with a heart rate all along, and then everything that is saved, handed over, exported, shared or sent of it.
    @Test(arguments: [HikeSide.phone, .watch]) func noHikeHasIt(recorder: HikeSide) throws {
        let both = try started(on: recorder)
        both.phone.pair.isWatched = true
        run(1800, both)
        // Else this would find nothing anywhere.
        let word = both.watch.pair.speak(at: both.now, isAsking: true)
        #expect(try word?.heart != nil && says(#require(word).encoded()))

        for device in [both.phone, both.watch] {
            let store = HikeStore(root: try temporaryFolder())
            let copy = try #require(device.shown)
            // Under way, with what the other device needs to follow it.
            try store.take(copy, device.paper)
            #expect(try files(in: store.root).count >= 2)
            for file in try files(in: store.root) { #expect(try !says(Data(contentsOf: file)), "\(file)") }
        }
        both.phone.press(.end, at: both.now)
        both.run(3)
        for device in [both.phone, both.watch] {
            let store = HikeStore(root: try temporaryFolder())
            let copy = try #require(device.saved.values.first)
            try store.take(copy)
            let recording = copy.recording

            let (out, file) = (try temporaryFolder(), try temporaryFolder().appending(path: "hike"))
            #expect(try store.export(to: out).files.count == 1)
            let parcel = try store.parcel(of: recording)
            try parcel.write(to: file)
            #expect(!says(parcel.gps))
            for file in try files(in: store.root) + files(in: out) + [file] {
                #expect(try !says(Data(contentsOf: file)), "\(file)")
            }
            let gpx = HikeGPX.string(name: recording.hikeName, fixes: try store.track(of: recording))
            #expect(gpx.contains("<trkpt") && !says(Data(gpx.utf8)))
            let cut = try store.cut(of: recording, leavingOut: .quarterMile, used: [], secret: Data(count: 32))
            #expect(cut.line.length > 0 && !says(cut.line.body))
            // What goes into Apple Health from the iPhone.
            #expect(try !says(Data("\(#require(try store.workout(of: recording)))".utf8)))
        }
    }
}
