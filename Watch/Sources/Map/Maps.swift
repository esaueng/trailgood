import Foundation
import Observation
import Synchronization
import TrailKit

/// The files of the full map: all of Michigan from far away, which comes with the app, and the regions from close up that are
/// on this watch.
///
/// To open one its head is read, which takes a moment, so nobody on the main thread waits for that. They stay open for the next time. What
/// is read of them after that is let go of when the map is closed.
final class MapsOnWatch: Sendable {
    /// A file, to see whether it is still the same one.
    private struct Mark: Equatable {
        var url: URL
        var size: Int?
        var date: Date?

        init(_ url: URL) {
            self.url = url
            // One that asks for them again would get what it knew before.
            let values = try? URL(filePath: url.path).resourceValues(forKeys: [
                .fileSizeKey, .contentModificationDateKey,
            ])
            (size, date) = (values?.fileSize, values?.contentModificationDate)
        }
    }

    private let find: @Sendable () -> [URL]
    private let note: @Sendable (URL) -> StepNotes.Step?
    private let state = Mutex<(marks: [Mark], files: MapFiles)?>(nil)

    /// - Parameters:
    ///   - note: The step in which one of them is drawn. Nil for those that nothing can take the place of.
    ///   - find: Which files there are now. It isn't called on the main thread.
    init(
        note: @escaping @Sendable (URL) -> StepNotes.Step? = { _ in nil }, _ find: @escaping @Sendable () -> [URL]
    ) { (self.note, self.find) = (note, find) }

    /// The regions of a shelf, and all of the state from the app.
    convenience init(_ shelf: MapShelf) {
        self.init(note: shelf.begin(drawing:)) {
            var regions = shelf.files
            #if DEBUG
                if let other = ProcessInfo.processInfo.environment["MAPS_FROM"] {
                    regions = MapFiles.files(in: URL(filePath: other, directoryHint: .isDirectory))
                }
            #endif
            return regions + (Bundle.main.url(forResource: "Map", withExtension: nil).map(MapFiles.files) ?? [])
        }
    }

    static let ofTheApp = MapsOnWatch(.ofTheApp)

    /// The note that a file is being drawn from. To be ended once that is done.
    func begin(drawing file: URL) -> StepNotes.Step? { note(file) }

    /// Those that are open already.
    var open: MapFiles? { state.withLock { $0?.files } }

    /// All that are there now. Only when there are others than the last time they are opened again.
    @concurrent
    func files() async -> MapFiles {
        let marks = find().map(Mark.init)
        if let known = state.withLock({ $0 }), known.marks == marks { return known.files }
        let new = MapFiles(marks.map(\.url))
        state.withLock { $0 = (marks, new) }
        return new
    }

    /// Lets go of what can be read again.
    func forget() { open?.forget() }
}

extension MapShelf {
    /// The maps from close up that the iPhone has sent.
    static let ofTheApp: MapShelf = {
        var folder = URL.applicationSupportDirectory.appending(path: "Maps", directoryHint: .isDirectory)
        #if DEBUG
            // Each UI test has its own.
            if let root = ProcessInfo.processInfo.environment["TRAILS_ROOT"] {
                folder = URL(filePath: root + "-maps", directoryHint: .isDirectory)
            }
        #endif
        return MapShelf(folder: folder, notes: .ofTheApp)
    }()
    /// Until the iPhone says otherwise.
    static let isWanted = Setting<Bool>("wantsMaps") { true }
}

extension MapTrailName {
    /// Only that something is closed is said on the map itself. The card has the rest.
    init(_ hike: Hike) {
        let isShut = [.closed, .partlyClosed].contains(hike.access.status)
        self.init(name: hike.name, note: isShut ? NoticeText(hike).brief : nil)
    }
}

/// What the full map needs of the trails and of the land. Working out the outlines takes a moment, so they are kept while the
/// app runs.
@MainActor @Observable
final class MapTrailsKeeper {
    private let maps: MapsOnWatch
    private let make: @Sendable (Edition, Task<Void, Never>?) -> TrailsOnMap
    @ObservationIgnored private var trails: TrailsOnMap?
    /// What is closed around the last hike.
    @ObservationIgnored private var closures: ClosuresAround?
    /// Counts how often other maps have come. A map that is open looks for them then.
    private(set) var changes = 0

    /// - Parameter make: Other trails only in tests. They wait for the end of those before.
    init(
        _ maps: MapsOnWatch = .ofTheApp,
        make: @escaping @Sendable (Edition, Task<Void, Never>?) -> TrailsOnMap = { TrailsOnMap($0, after: $1) }
    ) {
        (self.maps, self.make) = (maps, make)
    }

    /// It reads nothing yet, so the map can be there at once.
    func studio(for edition: Edition, scale: Double) -> MapStudio {
        if let trails, trails.edition === edition { return MapStudio(maps: maps, trails: trails, scale: scale) }
        let ending = trails.map { old in Task { await old.stop() } }
        let new = make(edition, ending)
        trails = new
        return MapStudio(maps: maps, trails: new, scale: scale)
    }

    /// What the map has in red around the hike under way: with the exact lines once they are read, and until then from what is
    /// in memory, so it is there from the first picture on.
    func closures(_ question: ClosuresAround.Question, in edition: Edition) -> ClosuresAround {
        if let closures, closures.question == question { return closures }
        let new = edition.answer(question)
        closures = new
        return new
    }

    /// Reads the exact lines, once for a hike. Nil where they can't be read, and then they are asked for again the next time.
    func exactClosures(_ question: ClosuresAround.Question, in edition: Edition) async -> ClosuresAround? {
        let known = closures(question, in: edition)
        if known.exact != nil { return known }
        guard let exact = try? await edition.exactly(known) else { return nil }
        // Another hike can have come meanwhile.
        if closures?.question == question { closures = exact }
        return exact
    }

    /// A map has come or gone.
    func landHasChanged() { changes += 1 }

    /// Nobody looks at the map any more.
    func forget() { maps.forget() }
}
