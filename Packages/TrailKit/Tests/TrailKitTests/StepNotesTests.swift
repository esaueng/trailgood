import Foundation
import Synchronization
import Testing

@testable import TrailKit

struct StepNotesTests {
    private let folder: URL
    private let trails = StepNotes.Thing.edition(7)
    private let list = StepNotes.Thing(.own, "abc")

    init() throws { folder = try temporaryFolder().appending(path: "Notes") }

    /// The app opens. Whatever an earlier one had begun is still on the disk, as after a crash.
    private func open(build: String = "1", isInFront: Bool = true, disk: Disk = Disk()) -> StepNotes {
        let notes = StepNotes(folder: folder, build: build, disk: disk)
        notes.app(isInFront: isInFront)
        return notes
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func aStepThatEndsLeavesNothing() {
        let notes = open()
        let step = notes.begin(.open, [trails])
        #expect(files == ["1-1"])
        step.end()
        // However often it is said.
        step.end()
        #expect(files.isEmpty && !open().isAside(trails))
    }

    @Test func inFrontOneTimeIsEnough() {
        _ = open().begin(.open, [trails])
        let next = open()
        #expect(next.isAside(trails) && next.aside == [trails] && files == ["aside"])
        // It stays so, and only for that very thing.
        #expect(open().isAside(trails) && !open().isAside(.edition(8)) && !open().isAside(list))
    }

    /// watchOS ends apps there.
    @Test func inTheBackgroundItTakesTwoInARow() {
        _ = open(isInFront: false).begin(.open, [trails])
        let second = open(isInFront: false)
        #expect(!second.isAside(trails))
        _ = second.begin(.open, [trails])
        #expect(open().isAside(trails))
    }

    @Test func aStepThatEndsWellInBetweenCounts() {
        _ = open(isInFront: false).begin(.open, [trails])
        open(isInFront: false).begin(.open, [trails]).end()
        _ = open(isInFront: false).begin(.open, [trails])
        #expect(!open().isAside(trails))
    }

    /// Once in the background, and then before the hiker's eyes.
    @Test func inFrontAfterTheBackground() {
        _ = open(isInFront: false).begin(.open, [trails])
        _ = open().begin(.open, [trails])
        #expect(open().isAside(trails))
    }

    @Test func theNoteFollowsTheAppToTheBackgroundAndBack() {
        var notes = open()
        _ = notes.begin(.show, [trails])
        notes.app(isInFront: false)
        notes = open(isInFront: false)
        #expect(!notes.isAside(trails))
        _ = notes.begin(.show, [list])
        notes.app(isInFront: true)
        #expect(open().aside == [list])
    }

    @Test func whatWouldCostTheHikerSomethingNeedsTwoInFrontToo() {
        _ = open().begin(.follow, [trails], needsTwo: true)
        let second = open()
        #expect(!second.isAside(trails))
        _ = second.begin(.follow, [trails], needsTwo: true)
        #expect(open().isAside(trails))
    }

    @Test func anotherBuildTriesEverythingAgain() {
        _ = open().begin(.open, [trails])
        #expect(open().isAside(trails))
        _ = open().begin(.readOwn, [list])
        // The update came right after that crash.
        let updated = open(build: "2")
        #expect(updated.aside.isEmpty)
        _ = updated.begin(.open, [trails])
        #expect(open(build: "2").aside == [trails])
    }

    /// If the first guess was wrong, the next launch blames the other.
    @Test func ofSeveralTheLastIsBlamed() {
        var notes = open()
        _ = notes.begin(.open, [trails])
        _ = notes.begin(.readOwn, [list])
        notes = open()
        #expect(notes.aside == [list])
        _ = notes.begin(.open, [trails])
        #expect(Set(open().aside) == [list, trails])
    }

    @Test func aStepLearnsWhatItIsAbout() {
        let file = StepNotes.Thing(.parcel, "x")
        _ = open().begin(.unpack, [file]).add(trails)
        #expect(open().aside == [file, trails])
        _ = open().begin(.lookAtRoutes, [file]).turn(to: [list])
        #expect(open().aside == [file, trails, list])
    }

    @Test(arguments: [
        "", "\n\n", "1\nfront", "1\nfront\none\nedition 7", "1\nfront\none\nnonsense 7\nend", "\u{0}\u{1}",
    ])
    func aDamagedNoteChangesNothing(_ text: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["1-1", "aside", "2-1.new", "other"] {
            try Data(text.utf8).write(to: folder.appending(path: name))
        }
        try Data([0xff, 0xfe, 0x00]).write(to: folder.appending(path: "3-1"))
        let notes = open()
        #expect(notes.aside.isEmpty)
        _ = notes.begin(.open, [trails])
        #expect(open().aside == [trails] && files == ["aside"])
    }

    /// Its folder is a file, or the disk is full.
    @Test func whereNothingCanBeWrittenTheAppGoesOn() throws {
        try Data().write(to: folder)
        var notes = open()
        notes.begin(.open, [trails]).end()
        #expect(!open().isAside(trails))
        try FileManager.default.removeItem(at: folder)

        let isFull = Mutex(false)
        var disk = Disk()
        disk.willWrite = { if isFull.withLock({ $0 }) { throw POSIXError(.ENOSPC) } }
        // It fills up between a note and what is made of it.
        _ = open(disk: disk).begin(.open, [trails])
        isFull.withLock { $0 = true }
        for _ in 0..<2 {
            notes = open(disk: disk)
            #expect(notes.isAside(trails) && files == ["1-1"])
            notes.begin(.readOwn, [list]).end()
        }
        isFull.withLock { $0 = false }
        #expect(open(disk: disk).isAside(trails) && files == ["aside"])
    }

    /// Nothing waits for the disk then, but the note is there.
    @Test func duringAHikeThereAreNotesToo() {
        let notes = open()
        notes.app(isHiking: true)
        _ = notes.begin(.open, [trails])
        #expect(files == ["1-1"] && open().isAside(trails))
    }

    @Test func whatIsOverIsForgotten() {
        _ = open().begin(.open, [trails])
        let notes = open()
        #expect(notes.hasAsideNewer(than: 6) && !notes.hasAsideNewer(than: 7))
        notes.forget { $0.edition.map { $0 <= 7 } ?? false }
        #expect(notes.aside.isEmpty && open().aside.isEmpty)
    }

    @Test func theFileStaysSmall() {
        for number in 1...60 {
            _ = open().begin(.open, [.edition(number)])
        }
        let notes = open()
        #expect(notes.isAside(.edition(60)) && !notes.isAside(.edition(1)) && notes.aside.count <= 41)
    }

    @Test func aNameIsOneWord() {
        #expect(StepNotes.Thing(.parcel, "a b\nc/../d-1.x").name == "abc..d-1.x")
        #expect(
            StepNotes.Thing(.own, "").name == "-"
                && StepNotes.Thing(.own, String(repeating: "a", count: 999)).name.count == 120)
        #expect(
            StepNotes.Thing(.own, "7").edition == nil && StepNotes.Thing.edition(1_798_000_000).edition == 1_798_000_000
        )
    }

    @Test func aShortHashTellsThemApart() {
        var (a, b) = (ShortHash(), ShortHash())
        a.add(Data("one".utf8))
        b.add(Data("two".utf8))
        #expect(a.text != b.text && ShortHash().text == "cbf29ce484222325")
    }
}
