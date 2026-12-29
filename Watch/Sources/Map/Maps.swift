import Foundation
import TrailKit

extension MapFiles {
    /// Of the full map: all of Michigan from far away, which comes with the app, and the regions from close up that are on this
    /// watch.
    static func ofTheApp() -> MapFiles {
        var folders = [URL.applicationSupportDirectory.appending(path: "Maps", directoryHint: .isDirectory)]
        #if DEBUG
            if let other = ProcessInfo.processInfo.environment["MAPS_FROM"] {
                folders = [URL(filePath: other, directoryHint: .isDirectory)]
            }
        #endif
        if let own = Bundle.main.url(forResource: "Map", withExtension: nil) { folders.append(own) }
        return MapFiles(folders.flatMap(MapFiles.files))
    }
}

extension MapTrailName {
    /// Only that something is closed is said on the map itself. The card has the rest.
    init(_ hike: Hike) {
        let isShut = [.closed, .partlyClosed].contains(hike.access.status)
        self.init(name: hike.name, note: isShut ? NoticeText(hike).brief : nil)
    }
}

/// What the full map needs of the trails. Working out the outlines takes a moment, so they are kept while the app runs.
@MainActor
final class MapTrailsKeeper {
    private var known: (edition: Int, trails: TrailsOnMap, names: [MapTrailName])?

    func studio(for edition: Edition, scale: Double) -> MapStudio {
        if known?.edition != edition.number {
            known = (edition.number, TrailsOnMap(edition), edition.hikes.map(MapTrailName.init))
        }
        let now = known ?? (edition.number, TrailsOnMap(edition), [])
        return MapStudio(files: .ofTheApp(), trails: now.trails, names: now.names, scale: scale)
    }
}
