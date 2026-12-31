import CoreGraphics
import Foundation
import Observation
import TrailKit

/// Moves the full map and has it drawn: what a finger and the crown do, what is on the screen, and which pictures are still
/// missing. It knows no words and no buttons.
///
/// While the map moves, the pictures there are move with it. New ones are only made for what comes into sight, and sharper ones
/// once it rests. When nothing moves nothing is drawn.
@MainActor @Observable
final class MapEngine {
    // MARK: What the view shows

    private(set) var camera: MapCamera { didSet { lookHowFarOut() } }
    /// Where the map last came to rest. What only has to be right then, such as the words for VoiceOver, doesn't change in every
    /// frame of a move.
    private(set) var rested: MapCamera
    /// Farther out than `tellsPlaces`.
    private(set) var isFarOut = false
    /// Those that are needed now lie over what is left from before.
    private(set) var pictures: [MapStudio.Picture] = []
    /// The trail that was tapped.
    let picked: MapLayer
    /// The hike under way. It lies over the one that was tapped, as nothing may cover what is closed on it. Whoever opens the
    /// map during a hike wants to see that way, so it waits for nothing.
    let hike: MapLayer
    private(set) var names: [MapName] = []
    /// The trails in sight, and a place on each. The nearest to the middle first.
    private(set) var inSight: [(trail: Hike, place: WorldPoint)] = []
    /// The map stays around the hiker until they move it.
    private(set) var isFollowing = false
    /// The view has to call `step` for every frame.
    private(set) var isGliding = false

    // MARK: What the view says

    private(set) var studio: MapStudio
    /// The trails and closures that are on the map. Those that lie over it have to be of the same edition.
    var edition: Edition { studio.edition }
    @ObservationIgnored private(set) var size: CGSize
    /// What names have to stay clear of, in points of the screen.
    @ObservationIgnored var clear: [CGRect] = [] { didSet { if clear != oldValue { renewNames() } } }
    /// Trails whose name is said elsewhere.
    @ObservationIgnored var unnamed: Set<Hike.ID> = [] { didSet { if unnamed != oldValue { renewNames() } } }
    /// From farther out nobody can tell where the hiker is.
    @ObservationIgnored var tellsPlaces = 0.0 { didSet { lookHowFarOut() } }
    /// With Reduce Motion the map goes where it is told to at once, and stops where the finger does.
    @ObservationIgnored var isCalm = false
    /// Nothing is drawn while nobody looks. The view says when somebody does, also at first.
    @ObservationIgnored var isSeen = false {
        didSet {
            guard isSeen != oldValue else { return }
            guard isSeen else { return stop() }
            // What was drawn for the dimmed screen stays, and the rest comes in the usual way.
            if isRenewing {
                work?.cancel()
                work = nil
            }
            moved()
            // Such as the outlines, which a dimmed map from close up did without.
            if work == nil { improve() }
        }
    }

    // MARK: Inside

    /// Pictures from before that lie under the new ones, 2 MB each at most.
    private static let mostLeft = 6
    @ObservationIgnored private let scale: Double
    /// Where the hiker is.
    @ObservationIgnored private var me: WorldPoint?
    /// How far above the middle of the screen the map keeps them, points: over a card at the bottom.
    private(set) var lift = 0.0
    /// The zoom that pictures are made for now.
    @ObservationIgnored private var drawn: Int32
    @ObservationIgnored private var wanted: [MapPictureID] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The squares whose exact lines were asked for last. What can't be read isn't asked for again and again.
    @ObservationIgnored private var asked: Set<MapTileID> = []
    @ObservationIgnored private var hasOutlines = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var hasLand = false
    /// Other files have come while they were opened.
    @ObservationIgnored private var isLandOld = false
    /// Pictures from before the trails were there as they are now.
    @ObservationIgnored private var outdated: Set<MapPictureID> = []
    /// Another edition has come, and not all of the map is from it yet, with its trails.
    @ObservationIgnored private var isRenewing = false
    @ObservationIgnored private var naming: Task<Void, Never>?
    /// Something changed while names were set.
    @ObservationIgnored private var areNamesOld = false
    /// The view the names were set for.
    @ObservationIgnored private var named: MapCamera?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var isResting = true

    private enum Motion {
        /// Runs out after a finger has pushed the map, points a second.
        case push(CGVector)
        /// After the crown, around the middle.
        case zoom(to: Double)
        case glide(from: MapCamera, to: MapCamera, around: CGPoint?, start: Double, time: Double)
    }
    @ObservationIgnored private var motion: Motion?
    @ObservationIgnored private var lastFrame: Double?
    /// What the crown turns around. All of Michigan has another middle, and from there it goes back to this one.
    @ObservationIgnored private var aim: WorldPoint?
    /// Where the map was when the finger came down.
    @ObservationIgnored private var held: MapCamera?

    /// - Parameter scale: Pixels for each point.
    init(_ studio: MapStudio, camera: MapCamera, size: CGSize, scale: Double) {
        (self.studio, self.size, self.scale) = (studio, size, scale)
        let camera = camera.limited(size).onPixels(scale)
        (self.camera, rested) = (camera, camera)
        drawn = MapPictureID.step(camera.zoom)
        let sight = MapLayer.Sight(camera: camera, size: size)
        picked = MapLayer(studio, sight, isNeededAtOnce: false)
        hike = MapLayer(studio, sight, isNeededAtOnce: true)
    }

    /// The zoom the crown stands at.
    var zoom: Double {
        switch motion {
        case .zoom(let zoom): zoom
        case .glide(_, let to, _, _, _): to.zoom
        default: camera.zoom
        }
    }
    var zooms: ClosedRange<Double> { MapCamera.farthest(size)...MapCamera.closest }

    func resize(_ size: CGSize) {
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        set(camera)
    }

    /// Another edition takes the place of the one on the map, which stays where it is. Nothing that was worked out for the old
    /// one is used any more: its pictures only until there are new ones, and not at all on a dimmed screen.
    func use(_ studio: MapStudio) {
        for task in [work, reading, naming, opening] { task?.cancel() }
        (work, reading, naming, opening) = (nil, nil, nil, nil)
        (hasOutlines, hasLand, asked) = (false, false, [])
        self.studio = studio
        for layer in [picked, hike] { layer.use(studio) }
        (names, named, inSight) = ([], nil, [])
        pictures.removeAll { !wanted.contains($0.id) }
        outdated = Set(wanted)
        // Also when none is left: those that were on their way have been given up.
        isRenewing = true
        moved()
        if !isSeen { renewUnseen() }
    }

    /// Other maps of the land are on the watch now. What is on the screen stays until it is drawn from them.
    func renewLand() {
        (hasLand, isLandOld) = (false, opening != nil)
        // Else once somebody looks.
        if isSeen { open() }
    }

    // MARK: The finger and the crown

    func drag(by way: CGSize) {
        if held == nil {
            motion = nil
            held = camera
            aim = nil
            isFollowing = false
        }
        guard let held else { return }
        var new = held
        new.middle.x -= way.width / held.world
        new.middle.y -= way.height / held.world
        set(new)
    }

    /// - Parameter speed: Of the finger as it left, points a second.
    func endDrag(speed: CGSize) {
        held = nil
        guard !isCalm, hypot(speed.width, speed.height) > 60 else { return rest() }
        // A finger on so small a screen is soon faster than the map can be read.
        let limit = min(1, 900 / hypot(speed.width, speed.height))
        begin(.push(CGVector(dx: speed.width * limit, dy: speed.height * limit)))
    }

    func turn(to zoom: Double) {
        let zoom = min(max(zoom, zooms.lowerBound), zooms.upperBound)
        guard abs(zoom - self.zoom) > 0.0001 else { return }
        if aim == nil { aim = camera.middle }
        if isCalm { set(MapCamera(middle: middle(at: zoom), zoom: zoom)) } else { begin(.zoom(to: zoom)) }
    }

    /// While the map follows the hiker it is around them.
    private func middle(at zoom: Double) -> WorldPoint {
        if isFollowing, let me { around(me, at: zoom).middle } else { aim ?? camera.middle }
    }

    private func around(_ me: WorldPoint, at zoom: Double) -> MapCamera {
        MapCamera(middle: WorldPoint(x: me.x, y: me.y + lift / MapCamera.world(at: zoom)), zoom: zoom)
    }

    /// Twice as close, around a place on the screen that stays where it is.
    func comeCloser(around point: CGPoint, by steps: Double = 1) {
        let zoom = min(self.zoom + steps, zooms.upperBound)
        // The hiker stays in the middle.
        let point = isFollowing ? me.map { camera.point($0, in: size) } ?? point : point
        glide(to: camera.zoomed(to: zoom, around: point, in: size), around: point)
    }

    /// Moves the map, but no closer.
    func move(by way: CGSize) {
        isFollowing = false
        var new = camera
        new.middle.x += way.width / camera.world
        new.middle.y += way.height / camera.world
        glide(to: new)
    }

    // MARK: The hiker

    /// Where they are now. The map goes along while it follows them.
    func hiker(at place: WorldPoint?) {
        me = place
        if isFollowing, held == nil, let place, motion == nil || isZooming {
            set(around(place, at: camera.zoom))
        }
    }

    private var isZooming: Bool { if case .zoom = motion { true } else { false } }

    /// Back to the hiker, and along with them from then on.
    /// - Parameters:
    ///   - zoom: As close as this at least. From closer up it stays.
    ///   - lift: How far above the middle of the screen they are, points.
    func follow(zoom: Double, lift: Double = 0) {
        isFollowing = true
        self.lift = lift
        guard let me else { return }
        glide(to: around(me, at: max(zoom, camera.zoom)))
    }

    /// More or less of the bottom of the map is covered now. As long as the map follows the hiker they stay in sight.
    func keep(lift: Double) {
        guard lift != self.lift else { return }
        self.lift = lift
        if isFollowing, held == nil, let me { glide(to: around(me, at: zoom)) }
    }

    // MARK: Motion

    private func begin(_ new: Motion) {
        if motion == nil { lastFrame = nil }
        motion = new
        isGliding = true
        resting?.cancel()
        isResting = false
    }

    private func glide(to new: MapCamera, around point: CGPoint? = nil) {
        aim = nil
        let new = new.limited(size)
        let way = camera.point(new.middle, in: size)
        let isFar = hypot(way.x - size.width / 2, way.y - size.height / 2) > 3 * size.height
        guard !isCalm, !isFar else {
            motion = nil
            return set(new)
        }
        begin(.glide(from: camera, to: new, around: point, start: ProcessInfo.processInfo.systemUptime, time: 0.35))
    }

    /// The next frame.
    func step(at time: Double = ProcessInfo.processInfo.systemUptime) {
        let passed = min(max(time - (lastFrame ?? time - 1 / 60), 0), 0.1)
        lastFrame = time
        switch motion {
        case nil: break
        case .push(let speed):
            var new = camera
            new.middle.x -= speed.dx * passed / camera.world
            new.middle.y -= speed.dy * passed / camera.world
            let left = exp(-passed * 4)
            let next = CGVector(dx: speed.dx * left, dy: speed.dy * left)
            motion = hypot(next.dx, next.dy) > 12 ? .push(next) : nil
            set(new)
        case .zoom(let target):
            let left = (target - camera.zoom) * exp(-passed * 16)
            motion = abs(left) > 0.002 ? .zoom(to: target) : nil
            let zoom = abs(left) > 0.002 ? target - left : target
            set(MapCamera(middle: middle(at: zoom), zoom: zoom))
        case .glide(let from, let to, let point, let start, let time0):
            let share = min(max((time - start) / time0, 0), 1)
            let eased = share * share * (3 - 2 * share)
            let zoom = from.zoom + (to.zoom - from.zoom) * eased
            motion = share < 1 ? motion : nil
            if share >= 1 {
                set(to)
            } else if let point {
                set(from.zoomed(to: zoom, around: point, in: size))
            } else {
                // So that the way on the screen is even, however much closer it gets.
                let (a, b, now) = (1 / from.world, 1 / to.world, 1 / MapCamera.world(at: zoom))
                let way = abs(a - b) > a * 1e-9 ? (a - now) / (a - b) : eased
                set(
                    MapCamera(
                        middle: WorldPoint(
                            x: from.middle.x + (to.middle.x - from.middle.x) * way,
                            y: from.middle.y + (to.middle.y - from.middle.y) * way), zoom: zoom))
            }
        }
        // Also where the map ends and nothing moved any more.
        if motion == nil {
            isGliding = false
            rest()
        }
    }

    private func set(_ new: MapCamera) {
        let new = new.limited(size)
        guard new != camera || wanted.isEmpty else { return }
        camera = new
        moved()
        rest()
    }

    // MARK: Rest

    /// After a moment without a move the map is drawn as sharp as it can be.
    private func rest() {
        resting?.cancel()
        guard motion == nil, held == nil else {
            isResting = false
            return
        }
        resting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func settle() {
        guard motion == nil, held == nil else { return }
        isResting = true
        // Pictures are only made for some zooms, so the map goes to the nearest of them: at most 4% closer or farther.
        let step = MapPictureID.step(camera.zoom)
        let zoom = min(max(Double(step) / MapPictureID.steps, zooms.lowerBound), zooms.upperBound)
        let new = MapCamera(middle: camera.middle, zoom: zoom).onPixels(scale)
        if new != camera { camera = new }
        if new != rested { rested = new }
        moved()
    }

    // MARK: Pictures

    /// Looks what is missing now.
    private func moved() {
        moveLayers()
        guard isSeen else { return }
        let step = MapPictureID.step(camera.zoom)
        // A new zoom waits until the crown rests, unless what is there would be stretched too much.
        if isResting || abs(camera.zoom - Double(drawn) / MapPictureID.steps) > 0.75 { drawn = step }
        let next = MapPictureID.covering(camera, step: drawn, size: size, margin: 24)
        if next != wanted {
            wanted = next
            arrange()
        }
        open()
        draw()
        if named.map({ abs($0.zoom - camera.zoom) > 0.3 || far(from: $0) > 50 }) ?? true
            || isResting && named != camera
        {
            renewNames()
        }
    }

    private func moveLayers() {
        let sight = MapLayer.Sight(camera: camera, size: size, isResting: camera == rested, isSeen: isSeen)
        for layer in [picked, hike] { layer.look(sight) }
    }

    private func lookHowFarOut() {
        let isFar = camera.zoom < tellsPlaces
        if isFar != isFarOut { isFarOut = isFar }
    }

    /// Points
    private func far(from other: MapCamera) -> Double {
        hypot(other.middle.x - camera.middle.x, other.middle.y - camera.middle.y) * camera.world
    }

    /// The best picture there is lies on top, and what nobody sees any more is gone.
    private func arrange() {
        let needed = Set(wanted)
        let there = pictures.filter { needed.contains($0.id) }
        guard there.count < needed.count else {
            pictures = there
            return
        }
        let a = camera.place(at: .zero, in: size)
        let b = camera.place(at: CGPoint(x: size.width, y: size.height), in: size)
        let left = pictures.filter { picture in
            let (corner, width) = (picture.id.square.corner, picture.id.square.width)
            return !needed.contains(picture.id) && corner.x < b.x && corner.x + width > a.x && corner.y < b.y
                && corner.y + width > a.y
        }
        pictures = left.suffix(Self.mostLeft) + there
    }

    private var missing: MapPictureID? {
        wanted.first { id in !pictures.contains { $0.id == id } } ?? wanted.first { outdated.contains($0) }
    }

    private func draw() {
        guard work == nil, isSeen, missing != nil else { return }
        work = Task { [weak self] in
            while let self, isSeen, let id = missing, !Task.isCancelled {
                // It can get old again while it is made.
                let wasOld = outdated.remove(id) != nil
                let picture = await studio.picture(id)
                guard !Task.isCancelled else {
                    if wasOld { outdated.insert(id) }
                    break
                }
                // One that can't be made is not asked for again.
                guard let picture else {
                    wanted.removeAll { $0 == id }
                    pictures.removeAll { $0.id == id && $0.edition != edition.number }
                    continue
                }
                guard wanted.contains(id) else {
                    // The one from before can still be there, and be wanted again.
                    if wasOld { outdated.insert(id) }
                    continue
                }
                pictures.removeAll { $0.id == id }
                pictures.append(picture)
                arrange()
            }
            // Otherwise there may be a new one already.
            guard let self, !Task.isCancelled else { return }
            work = nil
            lookWhatIsRenewed()
            improve()
        }
    }

    /// The first pictures of a new edition can be without its trails, and so without what it has closed.
    private func lookWhatIsRenewed() {
        if hasOutlines, work == nil, missing == nil, pictures.allSatisfy({ $0.edition == edition.number }) {
            isRenewing = false
        }
    }

    /// With the wrist down the map stays on the screen, and nothing is drawn but this: once another edition has come, each
    /// picture is made a single time. Those of the old one go before, as something on them can be closed now.
    private func renewUnseen() {
        guard isRenewing else { return }
        work?.cancel()
        pictures.removeAll { $0.edition != edition.number }
        outdated = []
        drawn = MapPictureID.step(camera.zoom)
        wanted = MapPictureID.covering(camera, step: drawn, size: size, margin: 24)
        work = Task { [weak self, studio, wanted] in
            var new: [MapStudio.Picture] = []
            for id in wanted {
                guard self != nil, !Task.isCancelled else { return }
                if let picture = await studio.finished(id) { new.append(picture) }
            }
            guard let self, !Task.isCancelled else { return }
            (work, isRenewing, pictures) = (nil, false, new)
        }
    }

    /// Until the files are open the trails are on plain land.
    private func open() {
        guard !hasLand, opening == nil else { return }
        opening = Task { [weak self, studio] in
            let land = await studio.open()
            guard let self, !Task.isCancelled else { return }
            (opening, hasLand) = (nil, !isLandOld)
            isLandOld = false
            open()
            guard pictures.contains(where: { $0.land != land }) || work != nil else { return }
            outdated.formUnion(pictures.filter { $0.land != land }.map(\.id))
            // One that is being made now can be without it too.
            outdated.formUnion(wanted.filter { id in !pictures.contains { $0.id == id } })
            draw()
            renewNames()
        }
    }

    /// The first pictures have no trails when nothing was opened yet. From close up those are drawn once more, where they
    /// really are.
    private func improve() {
        if !hasOutlines, reading == nil, isSeen {
            reading = Task { [weak self] in
                await self?.studio.getOutlines()
                guard let self, !Task.isCancelled else { return }
                (reading, hasOutlines) = (nil, true)
                drawAgain()
                lookWhatIsRenewed()
                improve()
            }
            return
        }
        let squares = Set(MapStudio.squares(wanted))
        guard reading == nil, !squares.isSubset(of: asked), pictures.contains(where: \.isRough) else { return }
        let wanted = wanted
        asked = squares
        reading = Task { [weak self] in
            guard let self else { return }
            let areThere = await studio.getExact(for: wanted)
            guard !Task.isCancelled else { return }
            reading = nil
            if areThere { drawAgain() }
            // The map may be elsewhere by now.
            improve()
        }
    }

    private func drawAgain() {
        outdated.formUnion(pictures.filter(\.isRough).map(\.id))
        draw()
        renewNames()
    }

    // MARK: Names

    private func renewNames() {
        guard isSeen, size.width > 0 else { return }
        guard naming == nil else { return areNamesOld = true }
        areNamesOld = false
        naming = Task { [weak self] in
            guard let self else { return }
            // What moves fast can't be read.
            let (camera, unnamed) = (camera, unnamed)
            // No name covers the hiker either, nor touches their arrow.
            let clear =
                clear
                + [me].compactMap(\.self).map {
                    let point = camera.point($0, in: size)
                    return CGRect(x: point.x - 21, y: point.y - 21, width: 42, height: 42)
                }
            let found = await studio.names(
                in: camera, size, clear: clear, shown: Set(names.map(\.id)), without: unnamed)
            guard !Task.isCancelled else { return }
            naming = nil
            (names, named) = (found.names, camera)
            inSight = found.trails
            let isElsewhere = self.camera != camera && (isResting || abs(camera.zoom - self.camera.zoom) > 0.3)
            if isElsewhere || areNamesOld { renewNames() }
        }
    }

    // MARK: Nobody looks

    private func stop() {
        for task in [work, reading, naming, opening, resting] { task?.cancel() }
        (work, reading, naming, opening) = (nil, nil, nil, nil)
        (motion, isGliding, held) = (nil, false, nil)
        named = nil
        asked = []
        // The last picture stays, so it is as sharp as it can be.
        settle()
        renewUnseen()
    }

    /// What is under a finger: all trails on the path within so many points, and no others.
    func trails(at point: CGPoint, within reach: Double) async -> [Hike] {
        let camera = camera
        var asked: MapStudio
        var found: [Hike]
        repeat {
            asked = studio
            found = await asked.trails(at: point, within: reach, in: camera, size)
            // Unless a newer edition has come meanwhile.
        } while asked !== studio
        return found
    }
}
