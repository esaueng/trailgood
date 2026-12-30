import TrailKit

/// The trails on the path that was tapped on the full map, and which of them the card shows. It knows them by their ids, so it
/// means the same trails when a newer edition comes.
@MainActor
struct PickedTrail {
    /// A trail as it lies over the map, in the place of all lines on its path.
    struct Lines {
        /// The edition they are from. With any other a closure could be missing.
        let edition: Int
        let ground: MapGround
        /// Where another trail on its path is closed. Its own line covers the one that said so.
        var closedByOthers: [[Coordinate]] = []
    }

    private(set) var trails: [Hike.ID]
    private(set) var index = 0
    /// Of the one shown. Nil until everything that is closed on it is known, also when that can't be read: until then its
    /// path is on the map as before, with what is closed there in red.
    private(set) var lines: Lines?
    /// Where the finger was.
    private(set) var tapped: WorldPoint?

    var trail: Hike.ID { trails[index] }

    /// Nil without a trail.
    init?(_ trails: [Hike], of edition: Edition, tapped: WorldPoint? = nil) {
        guard !trails.isEmpty else { return nil }
        (self.trails, self.tapped) = (trails.map(\.id), tapped)
        lines = Self.outline(trail, of: edition)
    }

    /// The next one on the same path.
    mutating func showNext(of edition: Edition) {
        index = (index + 1) % trails.count
        lines = Self.outline(trail, of: edition)
    }

    /// The same trail in a newer edition. Nil when it is gone.
    func followed(to edition: Edition) -> PickedTrail? {
        guard edition.outline(trail) != nil else { return nil }
        var new = self
        new.trails = trails.filter { edition.outline($0) != nil }
        new.index = new.trails.firstIndex(of: trail) ?? 0
        new.lines = Self.outline(trail, of: edition)
        return new
    }

    /// Of one that is closed as a whole the outline is enough: all of it is red.
    private static func outline(_ trail: Hike.ID, of edition: Edition) -> Lines? {
        guard let hike = edition.outline(trail), hike.access.status == .closed else { return nil }
        return Lines(edition: edition.number, ground: MapGround(hike))
    }

    /// Its exact lines and everything that is closed on them. From close up an outline would lie beside its trail. Nil when any
    /// of that can't be read.
    static func lines(of trail: Hike.ID, in edition: Edition) async -> Lines? {
        guard let full = try? await edition.hike(trail) else { return nil }
        return await lines(of: full, in: edition)
    }

    static func lines(of full: Hike, in edition: Edition) async -> Lines? {
        guard let closed = try? await edition.everythingClosedByOthers(on: full) else { return nil }
        return Lines(edition: edition.number, ground: MapGround(full), closedByOthers: closed)
    }

    /// Only those of the trail that is shown now, and none from before a newer edition.
    mutating func take(_ new: Lines) {
        guard new.ground.hike?.id == trail, new.edition >= lines?.edition ?? 0 else { return }
        lines = new
    }

    /// What may lie over the map of an edition.
    func lines(over edition: Edition) -> Lines? { lines?.edition == edition.number ? lines : nil }
}
