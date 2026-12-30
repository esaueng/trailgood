import Foundation
import Observation
import Synchronization
import TrailKit

/// The files of the full map: all of Michigan from far away, which comes with the app, and the regions from close up that are
/// on this watch.
///
/// To open one its list of tiles is read and unpacked, which takes a moment, so nobody on the main thread waits for that. They
/// stay open for the next time. The lists are small, and the tiles are let go of when the map is closed.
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
    private let state = Mutex<(marks: [Mark], files: MapFiles)?>(nil)

    /// - Parameter find: Which files there are now. It isn't called on the main thread.
    init(_ find: @escaping @Sendable () -> [URL]) { self.find = find }

    static let ofTheApp = MapsOnWatch {
        var folders = [URL.applicationSupportDirectory.appending(path: "Maps", directoryHint: .isDirectory)]
        #if DEBUG
            if let other = ProcessInfo.processInfo.environment["MAPS_FROM"] {
                folders = [URL(filePath: other, directoryHint: .isDirectory)]
            }
        #endif
        if let own = Bundle.main.url(forResource: "Map", withExtension: nil) { folders.append(own) }
        return folders.flatMap(MapFiles.files)
    }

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
    /// The hike under way with what this watch knows is closed on its trail, and what that was made of.
    @ObservationIgnored private var hike: (of: MapGround, from: Int?, edition: Int, ground: MapGround)?
    /// Where other trails on the path of a hike are closed.
    private var onHike: (hike: Hike.ID, lines: [[Coordinate]], edition: Int, closed: [[Coordinate]], isAll: Bool)?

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

    /// The hike under way as it lies over the full map. One from the iPhone can have begun on older trails, and its line covers
    /// what this watch knows is closed there. So that is on it too, from the first picture on.
    /// - Parameter number: The edition it began on. Nil when nobody knows.
    func ground(_ ground: MapGround, from number: Int?, in edition: Edition) -> MapGround {
        if let hike, hike.of === ground, hike.from == number, hike.edition == edition.number { return hike.ground }
        let new = ground.hike.flatMap { edition.withClosures($0, from: number) }.map { MapGround($0) } ?? ground
        hike = (ground, number, edition.number, new)
        return new
    }

    /// Where other trails on the path of the hike under way are closed, as far as that is known by now.
    func closedByOthers(on hike: Hike, in edition: Edition) -> [[Coordinate]] {
        known(on: hike, in: edition)?.closed ?? []
    }

    /// Reads that, once for a hike. Where it can't be read it is asked for again the next time.
    /// - Parameter number: The edition the hike began on. Nil when nobody knows.
    func readClosedByOthers(on hike: Hike, from number: Int?, in edition: Edition) async {
        if known(on: hike, in: edition)?.isAll == true { return }
        let all = try? await edition.everythingClosedByOthers(on: hike, from: number)
        let closed: [[Coordinate]]
        if let all { closed = all } else { closed = await edition.closedByOthers(on: hike, from: number) }
        guard !Task.isCancelled else { return }
        onHike = (hike.id, hike.lines, edition.number, closed, all != nil)
    }

    /// Two routes can have the same id. The same lines are compared at once.
    private func known(on hike: Hike, in edition: Edition) -> (closed: [[Coordinate]], isAll: Bool)? {
        guard let onHike, onHike.hike == hike.id, onHike.edition == edition.number, onHike.lines == hike.lines
        else { return nil }
        return (onHike.closed, onHike.isAll)
    }

    /// Nobody looks at the map any more.
    func forget() {
        maps.forget()
        hike = nil
    }
}
