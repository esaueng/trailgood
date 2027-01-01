import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import TrailKit
import UniformTypeIdentifiers
import WaterKit

/// Adding photos to a finished hike, from the picked file to what is on the disk.
@MainActor
@Suite(.serialized)
struct HikePhotosTests {
    /// Hands over a file as the picker does, or fails.
    private final class Picked: PhotoSource {
        let original: URL?
        let isSlow: Bool
        let asked = Mutex(false)

        init(_ original: URL?, isSlow: Bool = false) { (self.original, self.isSlow) = (original, isSlow) }

        func file() async throws -> URL {
            asked.withLock { $0 = true }
            if isSlow { try? await Task.sleep(for: .milliseconds(400)) }
            guard let original else { throw URLError(.notConnectedToInternet) }
            let copy = try HikePhotos.newFile(original.pathExtension)
            try FileManager.default.copyItem(at: original, to: copy)
            return copy
        }
    }

    private static let start = 1_766_000_000.0
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let store: HikeStore
    private let photos: HikePhotos
    private let hike: HikeRecording

    init() throws {
        store = HikeStore(root: folder.appending(path: "Hikes", directoryHint: .isDirectory))
        photos = HikePhotos(store)
        hike = try Self.walk(in: store)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// 1 km to the north in 800 s.
    private static func walk(in store: HikeStore) throws -> HikeRecording {
        let recording = HikeRecording(hike: .withoutTrail(named: "Walk"), startedAt: start)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for second in stride(from: 0.0, through: 800, by: 2) {
            writer.append(
                RawFormat.GPSLine(
                    ts: start + second, lat: 45 + second * 1.25 / 111_195, lon: -84, hacc: 5, spd: 1.25))
        }
        #expect(writer.flushAndWait())
        try store.close(recording)
        return try #require(store.saved(recording.id))
    }

    /// A drawn picture that says when and where it was taken. Those of another time look different.
    private func picture(
        _ seconds: Double?, width: Int = 400, height: Int = 300, as type: UTType = .jpeg
    ) throws -> URL {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(
            red: (seconds ?? 900).truncatingRemainder(dividingBy: 1000) / 1000, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var properties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: ["Model": "Secretmodel"],
            kCGImagePropertyGPSDictionary: [
                "Latitude": 20.5, "LatitudeRef": "N", "Longitude": 30.5, "LongitudeRef": "E",
                "HPositioningError": 900,
            ],
        ]
        if let seconds {
            let format = DateFormatter()
            (format.locale, format.timeZone) = (Locale(identifier: "en_US_POSIX"), TimeZone(secondsFromGMT: 0))
            format.dateFormat = "yyyy:MM:dd HH:mm:ss"
            properties[kCGImagePropertyExifDictionary] = [
                "DateTimeOriginal": format.string(from: Date(timeIntervalSince1970: Self.start + seconds)),
                "OffsetTimeOriginal": "+00:00",
            ]
        }
        let url = folder.appending(path: "\(UUID()).\(type.preferredFilenameExtension ?? "")")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(file))
        return url
    }

    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<3000 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue())
    }

    private func add(_ sources: [Picked]) async throws {
        photos.add(sources, to: hike)
        #expect(photos.adding?.count == sources.count)
        try await until { photos.adding == nil }
    }

    /// Everything in the folder of the hikes that has to do with photos.
    private var files: [String] {
        (FileManager.default.enumerator(atPath: store.root.path)?.allObjects as? [String] ?? [])
            .filter { $0.contains("/Photos/") }.sorted()
    }

    /// The originals that are on their way, of this start of the app.
    private var onTheWay: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: HikePhotos.folder.path)) ?? []
    }

    @Test func eachGetsItsPlaceAndNothingElseIsWritten() async throws {
        await photos.read(hike.id)
        #expect(photos.of(hike.id) == [])
        try await add([Picked(try picture(640)), Picked(try picture(nil)), Picked(try picture(160))])
        #expect(photos.outcomes[hike.id] == .init(added: 3))
        let all = try #require(photos.of(hike.id))
        #expect(all.map { $0.spot.map { ($0.along / 100).rounded() } } == [2, 8, nil])
        #expect(store.photos(of: hike.id) == all)

        #expect(files.count == 9 && onTheWay.isEmpty, "\(files), \(onTheWay)")
        for photo in all {
            let folder = photos.picture(of: photo.id, in: hike.id).deletingLastPathComponent()
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(Set(names) == ["about.json", "photo.jpg"])
            for name in names {
                let data = try Data(contentsOf: folder.appending(path: name))
                // The place in the photo isn't the one on the walk, so it must not be found anywhere.
                for word in ["Secretmodel", "Exif", "20.5", "GPS"] {
                    #expect(data.range(of: Data(word.utf8)) == nil, "\(word) in \(name)")
                }
            }
            let source = CGImageSourceCreateWithURL(photos.picture(of: photo.id, in: hike.id) as CFURL, nil)
            let read = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
            #expect(read?[kCGImagePropertyPixelWidth] as? Int == 400)
            #expect(read?[kCGImagePropertyGPSDictionary] == nil && read?[kCGImagePropertyTIFFDictionary] == nil)
            #expect(read?[kCGImagePropertyExifDictionary] == nil)
        }
        // The hike is as it was.
        #expect(store.saved(hike.id) == hike)
    }

    @Test func whatCannotBeLoadedDoesNotStopTheOthers() async throws {
        let words = folder.appending(path: "words.jpg")
        try Data("No picture".utf8).write(to: words)
        let one = try picture(100)
        try await add([Picked(nil), Picked(one), Picked(words), Picked(one), Picked(nil)])
        #expect(photos.outcomes[hike.id] == .init(added: 1, wereThere: 1, notLoaded: 2, noPicture: 1))
        #expect(files.count == 3 && onTheWay.isEmpty)
        // Gone with the next round.
        photos.add([Picked(nil, isSlow: true)], to: hike)
        #expect(photos.outcomes[hike.id] == nil)
        try await until { photos.adding == nil }
    }

    @Test func stoppedInTheMiddleTheFirstOnesStay() async throws {
        let last = Picked(try picture(300))
        let slow = Picked(try picture(200), isSlow: true)
        photos.add([Picked(try picture(100)), slow, last], to: hike)
        try await until { slow.asked.withLock { $0 } }
        #expect(photos.adding?.number == 2)
        photos.stop()
        #expect(photos.adding == nil)
        try await Task.sleep(for: .milliseconds(900))
        #expect(photos.of(hike.id)?.count == 1 && photos.outcomes[hike.id] == nil)
        #expect(files.count == 3 && onTheWay.isEmpty && !last.asked.withLock { $0 })
    }

    @Test func removingAndDeletingLeaveNoFiles() async throws {
        try await add([Picked(try picture(100)), Picked(try picture(200))])
        let all = try #require(photos.of(hike.id))
        try photos.remove(all[0].id, of: hike.id)
        #expect(photos.of(hike.id) == [all[1]] && files.count == 3)
        await photos.count()
        #expect(photos.total?.count == 1 && photos.total?.bytes ?? 0 > 500)

        // The hike is deleted while some are on their way.
        let slow = Picked(try picture(300), isSlow: true)
        photos.add([slow], to: hike)
        try await until { slow.asked.withLock { $0 } }
        try store.delete(hike)
        photos.forget(hike.id)
        try await Task.sleep(for: .milliseconds(900))
        #expect(files.isEmpty && onTheWay.isEmpty && photos.adding == nil && photos.of(hike.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: store.folder(of: hike).path))
        await photos.count()
        #expect(photos.total?.count == 0)
    }

    // MARK: While the hike or its photos change

    /// The same walk goes on for another 1 km, as the watch has recorded it.
    private func walkOn() throws {
        var longer = hike
        let old = try store.copy(of: hike)
        let more = stride(from: 802.0, through: 1600, by: 2).map { second in
            RawFormat.GPSLine(
                ts: Self.start + second, lat: 45 + second * 1.25 / 111_195, lon: -84, hacc: 5, spd: 1.25)
        }
        let all = old.lines + more
        let tracker = store.tracker(of: HikeCopy(hike, lines: all), on: TrailGraph(lines: []))
        longer.end(tracker.end(at: Self.start + 1600), fixes: all.count)
        try store.take(HikeCopy(longer, lines: all))
    }

    /// The page shows their new places at once. One was on its way in with the old recording.
    @Test func getTheirPlacesOnTheLongerHike() async throws {
        try await add([Picked(try picture(160)), Picked(try picture(1200))])
        #expect(photos.of(hike.id)?.map { $0.spot == nil } == [false, true])
        let slow = Picked(try picture(1440), isSlow: true)
        photos.add([slow], to: hike)
        try await until { slow.asked.withLock { $0 } }
        try walkOn()
        await photos.recordingHasChanged(hike.id)
        #expect(photos.of(hike.id)?.map { $0.spot.map { ($0.along / 100).rounded() } } == [2, 15])
        try await until { photos.adding == nil }
        let all = try #require(photos.of(hike.id))
        #expect(
            all.map { $0.spot.map { ($0.along / 100).rounded() } } == [2, 15, 18] && store.photos(of: hike.id) == all)
    }

    /// A first look at the page must not show what was read before the hike was replaced.
    @Test func whatIsReadMeanwhileIsReadAgain() async throws {
        try await add([Picked(try picture(1200))])
        for _ in 0..<20 {
            let other = HikePhotos(store)
            async let reading: Void = other.read(hike.id)
            try walkOn()
            await other.recordingHasChanged(hike.id)
            await reading
            #expect(other.of(hike.id) == store.photos(of: hike.id) && other.of(hike.id)?.first?.spot != nil)
            try store.take(HikeCopy(hike, lines: Array(store.copy(of: hike).lines.prefix(401))))
        }
    }

    /// Nobody has to count again once they were counted.
    @Test func theTotalStaysRight() async throws {
        await photos.count()
        #expect(photos.total?.count == 0)
        photos.add(
            [Picked(try picture(100)), Picked(try picture(200)), Picked(try picture(300), isSlow: true)], to: hike)
        try await until { photos.total?.count == 2 }
        #expect(photos.adding != nil)
        try await until { photos.total?.count == 3 && photos.adding == nil }
        let bytes = try #require(photos.total?.bytes)
        try photos.remove(#require(photos.of(hike.id)?.first?.id), of: hike.id)
        try await until { photos.total?.count == 2 }
        #expect(photos.total?.bytes ?? 0 < bytes)
        try store.delete(hike)
        photos.forget(hike.id)
        try await until { photos.total?.count == 0 }
    }

    /// What the app was doing when it was closed, and what it is doing now.
    @Test func tidiesOnlyWhatIsOld() async throws {
        try await add([Picked(try picture(100))])
        let new = try HikePhotos.newFile("jpg")
        let old = HikePhotos.folder.appending(path: "\(UUID()).jpg")
        let half = photos.picture(of: UUID(), in: hike.id).deletingLastPathComponent().appendingPathExtension("new")
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        for file in [new, old, half.appending(path: "photo.jpg")] { try Data("a".utf8).write(to: file) }
        // And a hike that was being replaced.
        let next = store.root.appending(path: "Next/\(hike.id)/Photos/\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: next.appending(path: "photo.jpg"))
        await photos.tidy()
        #expect(onTheWay == [new.lastPathComponent] && files.count == 3, "\(files)")
        try FileManager.default.removeItem(at: new)
    }

    /// Twenty photos of 48 megapixels. Each would take 190 MB as a whole picture, and all of them nearly 4 GB.
    @Test func twentyLargeOnesDoNotPileUp() async throws {
        let large = try [UTType.heic, .jpeg].map { try picture(100, width: 8064, height: 6048, as: $0) }
        let before = Self.memory
        let most = Mutex(before)
        let watching = Task.detached {
            while !Task.isCancelled {
                most.withLock { $0 = max($0, Self.memory) }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        var middle = 0
        photos.add((0..<20).map { Picked(large[$0 % 2]) }, to: hike)
        try await until {
            if photos.adding?.number ?? 0 <= 10 { middle = most.withLock { $0 } }
            return photos.adding == nil
        }
        watching.cancel()
        // Two pictures in turn, so that few are on the disk.
        #expect(photos.outcomes[hike.id] == .init(added: 2, wereThere: 18))
        let (all, half) = (most.withLock { $0 } - before, middle - before)
        print("Memory for twenty large photos: \(all / 1_000_000) MB, for the first ten: \(half / 1_000_000) MB")
        #expect(all < 400_000_000, "\(all / 1_000_000) MB")
        #expect(all - half < 60_000_000, "\(half / 1_000_000) MB, then \(all / 1_000_000) MB")
    }

    /// What iOS counts for the limit of the app, bytes.
    private nonisolated static var memory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}

struct PhotoWordsTests {
    private func photo(_ along: Double?, isOnce: Bool = true) -> HikePhoto {
        HikePhoto(
            takenAt: nil,
            spot: along.map {
                PhotoSpot(place: Coordinate(latitude: 45, longitude: -84), along: $0, isOnce: isOnce)
            }, addedAt: 0)
    }

    @Test func sayWhereItWas() {
        #expect(PhotoWords.short(photo(3).spot) == "At the start")
        #expect(PhotoWords.short(photo(1931).spot) == "\(Units.long(1931)) in")
        #expect(PhotoWords.short(photo(1931, isOnce: false).spot) == "\(Units.long(1931)) in or later")
        #expect(PhotoWords.short(photo(3, isOnce: false).spot).hasSuffix(" in or later"))
        #expect(PhotoWords.short(nil) == "No place")
        #expect(PhotoWords.long(nil).contains("don’t know where"))
    }

    @Test func sayWhatHasNoPlace() {
        #expect(PhotoWords.withoutPlace([photo(1)]) == nil && PhotoWords.withoutPlace([]) == nil)
        #expect(PhotoWords.withoutPlace([photo(nil)])?.hasPrefix("It has no place") == true)
        #expect(PhotoWords.withoutPlace([photo(1), photo(nil)])?.hasPrefix("1 of them has") == true)
        #expect(PhotoWords.withoutPlace([photo(nil), photo(nil), photo(2)])?.hasPrefix("2 of them have") == true)
        #expect(PhotoWords.onMap([photo(nil)]).isEmpty && PhotoWords.onMap([photo(1)]) == ", with 1 photo")
    }

    @Test func sayWhatDidNotComeIn() {
        #expect(PhotoWords.problems(.init(added: 3, wereThere: 1)).isEmpty)
        let problems = PhotoWords.problems(.init(notLoaded: 2, noPicture: 1, notSaved: 4, isNoRoom: true))
        #expect(
            problems == [
                "Couldn’t load 2 photos. They may only be in iCloud. Try again with a connection.",
                "TrailGood can’t read 1 photo.",
                "Couldn’t save 4 photos. Free some space on your iPhone and try again.",
            ])
    }
}
