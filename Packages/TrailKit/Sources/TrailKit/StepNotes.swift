import Foundation
import Synchronization

/// Keeps something that came from the iPhone from stopping the watch app each time it opens.
///
/// The system hands a file over again until the app has taken it in, and an edition is read at every launch. So one mistake
/// there, or one thing that takes too much memory, would lock the hiker out of an app that may be all they have in the
/// woods. A note is on the disk before each step with such a thing, and goes when the step is over. When the app opens and
/// finds one, it was stopped in the middle, and that thing is left aside.
///
/// ```
/// aside        which build of the app this is about, the last launch whose notes were counted, and what it leaves aside
/// 1-3          a step under way: the third since the app was opened
/// ```
///
/// Whether that was the thing's fault nobody can know, only guess:
/// - With the app in front one time is enough. There watchOS hardly ever ends an app, and the hiker sees it close.
/// - In the background it takes two in a row, as watchOS ends apps there whenever it needs the room, and that is no crash.
///
/// It holds for that very thing and that build of the app. All of this is as plain as can be, since nothing catches a mistake
/// in here: where a note can't be read or written, the app goes on as if there were none.
public final class StepNotes: Sendable {
    /// Something from the iPhone, by what can be known of it without opening it.
    public struct Thing: Hashable, Sendable {
        public enum Kind: String, Sendable {
            /// Trails and closures, by their number, and a file with some whose number nobody knows.
            case edition, parcel
            /// The hiker's routes and favorites, by their state, and a file with some.
            case own, list
            /// One route on the trails of one edition.
            case route
            /// What the iPhone has said, and a hike that it has handed over.
            case word, hike
            /// The map of a region, by its hash.
            case map
        }

        public let kind: Kind
        public let name: String

        /// - Parameter name: What isn't a plain letter or digit in it is left out, as it is a word in a line of a file.
        public init(_ kind: Kind, _ name: String) {
            let plain = name.unicodeScalars.filter {
                ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
                    || $0 == "."
            }
            self.kind = kind
            self.name = plain.isEmpty ? "-" : String(String.UnicodeScalarView(plain.prefix(120)))
        }

        public static func edition(_ number: Int) -> Thing { Thing(.edition, "\(number)") }

        /// A file from the iPhone, by its size and how it begins. Not by its name: the system and the inbox give the same file
        /// another one each time. The beginning of each file says which edition or list is in it, and nothing here takes it for
        /// more than bytes.
        static func file(_ kind: Kind, _ url: URL) -> Thing {
            var info = stat()
            guard stat(url.path, &info) == 0, let file = try? FileHandle(forReadingFrom: url) else {
                return Thing(kind, url.lastPathComponent)
            }
            defer { try? file.close() }
            var begin = ShortHash()
            begin.add((try? file.read(upToCount: beginning)) ?? Data())
            return Thing(kind, "\(info.st_size)-\(begin.text)")
        }

        /// How much of a file is read for that, bytes. It has to be little, as no note is there yet.
        static let beginning = 1 << 16

        /// The number of an edition. Nil for anything else.
        var edition: Int? { kind == .edition ? Int(name) : nil }

        fileprivate init?(line: Substring) {
            let words = line.split(separator: " ")
            guard words.count == 2, let kind = Kind(rawValue: String(words[0])) else { return nil }
            self.init(kind, String(words[1]))
        }
        fileprivate var line: String { "\(kind.rawValue) \(name)" }
    }

    /// Where the app can be stopped.
    public enum Place: String, Sendable, CaseIterable {
        /// Right where the system hands over a file.
        case keepTrails, keepOwn
        /// Trails and closures: taking them out of their file, opening them, showing them, and sorting them by how near they are.
        case unpack, open, show, sort
        /// The hiker's own: reading the list, showing it, and laying its routes on the trails.
        case readOwn, showOwn, lookAtRoutes
        /// What the iPhone says, and a hike from there.
        case hear, follow
        /// The maps of the regions: right where the system hands one over, looking whether it is a good one, and drawing it.
        case keepMap, takeMap, drawMap
    }

    /// One that is under way. `end` has to be called however it ends, also when it throws.
    public final class Step: Sendable {
        private let notes: StepNotes
        fileprivate let id: Int

        fileprivate init(_ notes: StepNotes, _ id: Int) { (self.notes, self.id) = (notes, id) }

        /// More is known of the thing by now.
        public func add(_ thing: Thing) { notes.change(id) { if !$0.contains(thing) { $0.append(thing) } } }
        /// Now it is about these.
        public func turn(to things: [Thing]) { notes.change(id) { $0 = things } }
        public func end() { notes.end(id) }
    }

    private struct Note {
        var things: [Thing]
        /// It takes two in a row in front too.
        var needsTwo: Bool
        var isInFront: Bool
    }

    private struct State {
        var aside: [Thing] = []
        /// Stopped once. That isn't enough to leave them aside.
        var once: [Thing] = []
        /// The last launch whose notes are in these. 0 before there was any.
        var counted = 0
        var steps: [Int: Note] = [:]
        var last = 0
        var isInFront = true
        var isHiking = false
    }

    private let folder: URL
    /// The version of the app.
    let build: String
    private let disk: Disk
    /// Counts the launches that have left notes.
    private let launch: Int
    private let state: Mutex<State>

    /// After so many they begin again at 1.
    static let launches = 1_000_000
    /// More than anyone ever has. So the file stays small, whatever happens.
    private static let most = 40
    private var asideFile: URL { folder.appending(path: "aside") }

    /// Finds out what has stopped the app the last time. To be made once, when the app opens and before anything else.
    /// - Parameter build: Which app this is. Another one tries everything again.
    public convenience init(folder: URL, build: String) { self.init(folder: folder, build: build, disk: Disk()) }

    init(folder: URL, build: String, disk: Disk) {
        let build = Thing(.word, build).name
        (self.folder, self.disk, self.build) = (folder, disk, build)
        var state = State()
        (state.aside, state.once, state.counted) = Self.read(folder.appending(path: "aside"), of: build)
        let counted = state.counted
        // By launch and step. Usually there are none, or those of the last launch.
        let files = disk.contents(of: folder)
        let left = files.compactMap { url -> (after: Int, step: Int, url: URL)? in
            let numbers = url.lastPathComponent.split(separator: "-").compactMap { Int($0) }
            guard numbers.count == 2, (1...Self.launches).contains(numbers[0]) else { return nil }
            // How many launches after the last one that was counted. Those before it are here only because they couldn't be
            // removed, or the app was stopped before that. Counted again, one time would become two.
            let after = counted == 0 ? numbers[0] : (numbers[0] - counted + Self.launches) % Self.launches
            return after > 0 && (counted == 0 || after < Self.launches / 2) ? (after, numbers[1], url) : nil
        }
        if let last = left.map(\.after).max() { state.counted = (counted + last - 1) % Self.launches + 1 }
        launch = state.counted % Self.launches + 1
        for after in Set(left.map(\.after)).sorted() {
            // Of several at the same time the one that began last is blamed. If it was another, that is the last the next time.
            let notes = left.filter { $0.after == after }.sorted { $0.step > $1.step }
            guard let note = notes.lazy.compactMap({ Self.readNote($0.url, of: build) }).first else { continue }
            let isEnough = note.isInFront && !note.needsTwo
            for thing in note.things {
                if isEnough || state.once.contains(thing) {
                    state.once.removeAll { $0 == thing }
                    if !state.aside.contains(thing) { state.aside.append(thing) }
                } else {
                    state.once.append(thing)
                }
            }
        }
        let new = state
        self.state = Mutex(state)
        // What they count for and that they were counted is one change of one file. Where that can't be written, the notes stay and
        // say the same the next time.
        if left.isEmpty || save(new) {
            for file in files where file.lastPathComponent != "aside" { try? disk.remove(file) }
        }
    }

    // MARK: What is left aside

    /// It has stopped this build of the app.
    public func isAside(_ thing: Thing) -> Bool { state.withLock { $0.aside.contains(thing) } }

    public var aside: [Thing] { state.withLock { $0.aside } }

    /// Newer trails and closures than these have come, and stopped the app.
    public func hasAsideNewer(than edition: Int) -> Bool {
        aside.contains { $0.kind == .parcel || $0.edition.map { $0 > edition } ?? false }
    }

    /// What doesn't matter any more.
    func forget(_ isOver: (Thing) -> Bool) {
        state.withLock { state in
            let before = state.aside.count
            state.aside.removeAll(where: isOver)
            if state.aside.count != before { _ = save(state) }
        }
    }

    // MARK: Steps

    /// Returns once the note is on the disk.
    /// - Parameters:
    ///   - needsTwo: Leaving it aside would cost the hiker something, so one time isn't enough in front either.
    ///   - isQuick: It comes often, and somebody waits. As during a hike the note is then only sure to be there after the app was
    ///     stopped, and not after the watch was.
    public func begin(_ place: Place, _ things: [Thing], needsTwo: Bool = false, isQuick: Bool = false) -> Step {
        let id = state.withLock { state in
            state.last += 1
            let note = Note(things: things, needsTwo: needsTwo, isInFront: state.isInFront)
            state.steps[state.last] = note
            write(note, state.last, isHiking: state.isHiking || isQuick)
            return state.last
        }
        #if DEBUG
            Self.stopHere(place)
        #endif
        return Step(self, id)
    }

    private func change(_ id: Int, _ change: (inout [Thing]) -> Void) {
        state.withLock { state in
            guard var note = state.steps[id] else { return }
            change(&note.things)
            guard note.things != state.steps[id]?.things else { return }
            state.steps[id] = note
            write(note, id, isHiking: state.isHiking)
        }
    }

    private func end(_ id: Int) {
        state.withLock { state in
            guard let note = state.steps.removeValue(forKey: id) else { return }
            try? disk.remove(url(id))
            // So it takes two in a row.
            let before = state.once.count
            state.once.removeAll { note.things.contains($0) }
            if state.once.count != before { _ = save(state) }
        }
    }

    /// The app has come to the front, or is in the background now. That holds for the steps under way too.
    public func app(isInFront: Bool) {
        state.withLock { state in
            guard state.isInFront != isInFront else { return }
            state.isInFront = isInFront
            for id in state.steps.keys {
                state.steps[id]?.isInFront = isInFront
                if let note = state.steps[id] { write(note, id, isHiking: state.isHiking) }
            }
        }
    }

    /// Nothing waits for the disk during a hike. A note is still there after the app was stopped, only not after the watch was.
    func app(isHiking: Bool) { state.withLock { $0.isHiking = isHiking } }

    #if DEBUG
        /// For UI tests, which want to see the app close and open again. Not in the app that people get:
        /// `scripts/check-watch-offline.sh` looks for the name.
        ///
        /// It is gone at once and tidies nothing up, as when the memory runs out. A trap would do the same, but the Mac writes a
        /// report of each, up to 20 minutes later, and XCTest then fails whatever test is running.
        public static func stopHere(_ place: Place) {
            guard ProcessInfo.processInfo.environment["TRAILGOOD_STOP_AT"] == place.rawValue else { return }
            print("Stopped by a test: \(place.rawValue)")
            kill(getpid(), SIGKILL)
            // Nothing after it may run.
            while true { sleep(1) }
        }
    #endif

    // MARK: Files

    private func url(_ id: Int) -> URL { folder.appending(path: "\(launch)-\(id)") }

    private func write(_ note: Note, _ id: Int, isHiking: Bool) {
        let lines =
            [build, note.isInFront ? "front" : "back", note.needsTwo ? "two" : "one"] + note.things.map(\.line)
            + ["end"]
        _ = write(lines, to: url(id), quickly: isHiking)
    }

    private static func readNote(_ url: URL, of build: String) -> Note? {
        guard let lines = lines(url), lines.count >= 4, lines[0] == build, lines.last == "end" else { return nil }
        let things = lines[3..<(lines.count - 1)].compactMap { Thing(line: $0) }
        return things.isEmpty
            ? nil : Note(things: things, needsTwo: lines[2] == "two", isInFront: lines[1] == "front")
    }

    private func save(_ state: State) -> Bool {
        // The last ones count: what came before them is old.
        let lines =
            [build, "counted \(state.counted)"] + state.aside.suffix(Self.most).map { "aside \($0.line)" }
            + state.once.suffix(Self.most).map { "once \($0.line)" }
        return write(lines, to: asideFile, quickly: state.isHiking)
    }

    private static func read(_ url: URL, of build: String) -> (aside: [Thing], once: [Thing], counted: Int) {
        guard let lines = lines(url) else { return ([], [], 0) }
        // Whichever build wrote it, as the notes of all are beside it.
        let counted = lines.first { $0.hasPrefix("counted ") }.flatMap { Int($0.dropFirst("counted ".count)) } ?? 0
        let number = (1...launches).contains(counted) ? counted : 0
        guard lines.first == build[...] else { return ([], [], number) }
        func things(_ word: String) -> [Thing] {
            lines.filter { $0.hasPrefix(word + " ") }.compactMap { Thing(line: $0.dropFirst(word.count + 1)) }
        }
        return (things("aside"), things("once"), number)
    }

    private func write(_ lines: [String], to url: URL, quickly: Bool) -> Bool {
        do {
            try disk.makeFolder(folder)
            let data = Data((lines.joined(separator: "\n") + "\n").utf8)
            if quickly { try disk.writeQuickly(data, to: url) } else { try disk.write(data, to: url) }
            return true
        } catch { return false }
    }

    /// Nil when there is none, or it is none of these.
    private static func lines(_ url: URL) -> [Substring]? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // Far more than it ever has, so a damaged one takes no memory.
        guard let data = try? file.read(upToCount: 1 << 16), let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text.split(separator: "\n")
    }
}

/// What a watch has left aside, so that the iPhone doesn't send it again and again. A newer build of the watch app says it no
/// more, and then it comes again.
public struct AsideWord: Sendable, Hashable {
    public var editions: Set<Int>
    /// The states of lists, as in `OwnWord`.
    public var own: Set<String>
    /// The hashes of maps.
    public var maps: Set<String>

    init(editions: Set<Int> = [], own: Set<String> = [], maps: Set<String> = []) {
        (self.editions, self.own, self.maps) = (editions, own, maps)
    }

    public init(_ things: [StepNotes.Thing]) {
        self.init(
            editions: Set(things.compactMap(\.edition)),
            own: Set(things.filter { $0.kind == .own }.map(\.name)),
            maps: Set(things.filter { $0.kind == .map }.map(\.name)))
    }

    public var isEmpty: Bool { editions.isEmpty && own.isEmpty && maps.isEmpty }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["editions": editions.sorted(), "own": own.sorted(), "maps": maps.sorted()] }

    /// What can't be read is as if it weren't said.
    public init(message: [String: Any]?) {
        self.init(
            editions: Set(message?["editions"] as? [Int] ?? []), own: Set(message?["own"] as? [String] ?? []),
            maps: Set(message?["maps"] as? [String] ?? []))
    }
}

/// Tells one thing from another without keeping it. Not safe against anyone who wants two to look the same.
public struct ShortHash: Sendable {
    /// Not an `Int`, as many watches have 32-bit ones.
    private var value: UInt64 = 0xcbf2_9ce4_8422_2325

    public init() {}

    public mutating func add(_ data: some Sequence<UInt8>) {
        for byte in data { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
    }

    public var text: String { String(value, radix: 16) }
}
