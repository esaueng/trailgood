import CoreLocation
import MapLibre
import Observation
import SwiftUI
import TrailKit

/// What a screen wants on the map. Something new to show is a new field here and a `MapPart` that draws it.
struct MapScene: Equatable {
    /// The trails of the state: a dot with a name for each, and their lines from close up.
    struct Trails: Equatable {
        /// Only these have a dot. Nil for all.
        var only: Set<Hike.ID>?
        /// These are drawn as something else, such as the walk.
        var without: Set<Hike.ID> = []
        /// Dots only where no line can be told from another: closer, the lines are what is tapped.
        var areDotsOnlyFar = false
    }

    /// The hike or route a screen is about.
    struct Walk: Equatable {
        /// In outline until all of it is read. Nil when the data no longer has the hike.
        var hike: Hike?
        /// A route over these trails, also one that can't be walked.
        var plan: RoutePlan?
        var walked: [[Coordinate]] = []
        /// After the hike only where the hiker walked is loud.
        var isOver = false
        /// The way back, when it is to be seen.
        var back: [Coordinate] = []
        /// What is still to come of the walk during the hike. Nil when there is none to follow.
        var ahead: [[Coordinate]]?

        static func == (a: Walk, b: Walk) -> Bool {
            a.hike == b.hike && a.plan?.hike == b.plan?.hike && a.walked == b.walked && a.isOver == b.isOver
                && a.back == b.back && a.ahead == b.ahead
        }

        /// What the whole map shows: where the hiker walked, the route, or all trails.
        var whole: [[Coordinate]] {
            isOver && !walked.isEmpty ? walked : (plan?.route ?? hike?.route).map { [$0.line] } ?? hike?.lines ?? []
        }
    }

    /// The route that is being drawn.
    struct Drawing: Equatable {
        /// The trails it can use, and a number for each time they were read. 0 until they are.
        var network: TrailNetwork?
        var reading = 0
        var line: [Coordinate] = []
        /// Its parts on land that may be private.
        var dots: [[Coordinate]] = []
        /// The start, the places that were tapped since, and where it has got to.
        var stops: [Coordinate] = []
        /// Tapped, while the trails there are still read.
        var waiting: Coordinate?

        static func == (a: Drawing, b: Drawing) -> Bool {
            a.reading == b.reading && a.line == b.line && a.dots == b.dots && a.stops == b.stops
                && a.waiting == b.waiting
        }
    }

    /// The hiker during a hike.
    struct You: Equatable {
        var place: Coordinate
        /// Degrees true. Nil when the phone doesn't know.
        var facing: Double?
    }

    var trails: Trails? = Trails()
    /// Routes that can be walked, all alike.
    var routes: [[Coordinate]] = []
    /// Their parts on land that may be private.
    var routeDots: [[Coordinate]] = []
    var walk: Walk?
    var drawing: Drawing?
    /// What of a hike goes to TrailGood.
    var parting: Parting?
    var you: You?
    /// During a hike the way back and closed parts lie over the names, those are larger, and a tap opens no other trail.
    var isOnTrail = false
    /// A place on the walk, such as the one under the finger on the elevation.
    var spot: Coordinate?
    /// One step of the rain map, under the trails.
    var rain: RainPicture?
    /// The regions, while a screen is about their maps.
    var regions: RegionLooks?
    /// For VoiceOver, which gets the same from the screen.
    var label = "Map of the trails. They are all in the list below."
}

/// Where a screen wants the map to be.
enum MapCamera: Equatable {
    /// Wherever the hiker has moved it. After another screen it goes back to there.
    case free
    /// All of this in the part of the map that can be seen, until the hiker moves it.
    case around(MapArea)
    /// Right where it is, whatever the sheet does: a finger is on it.
    case here
    /// With the hiker, until they move it. The way they face is up, or north.
    case following(turns: Bool)

    var isFollowing: Bool { if case .following = self { true } else { false } }
}

/// A part of the world, with north up.
struct MapArea: Equatable {
    var sw: Coordinate
    var ne: Coordinate

    init?(around places: some Sequence<Coordinate>) {
        guard let bounds = MLNCoordinateBounds(around: places) else { return nil }
        self.init(bounds)
    }

    init(_ bounds: MLNCoordinateBounds) {
        sw = Coordinate(latitude: bounds.sw.latitude, longitude: bounds.sw.longitude)
        ne = Coordinate(latitude: bounds.ne.latitude, longitude: bounds.ne.longitude)
    }
}

/// A look at the world from above: what is in the middle, how close, and which way is up. In the flat units of the map, 1
/// for the whole world, so that everything on screen is worked out from it alone.
struct MapPose: Equatable {
    var x = 0.0
    var y = 0.0
    var zoom = 0.0
    /// What is up, degrees from north.
    var direction = 0.0

    static func flat(_ place: Coordinate) -> (x: Double, y: Double) {
        let sine = sin(place.latitude * .pi / 180)
        return (place.longitude / 360 + 0.5, 0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi))
    }

    init(middle: Coordinate, zoom: Double, direction: Double) {
        (x, y) = Self.flat(middle)
        (self.zoom, self.direction) = (zoom, direction)
    }

    /// All of `area` in a space of `size`, but never closer than `closest`.
    init(_ area: MapArea, in size: CGSize, closest: Double) {
        let (sw, ne) = (Self.flat(area.sw), Self.flat(area.ne))
        (x, y) = ((sw.x + ne.x) / 2, (sw.y + ne.y) / 2)
        let across = max((ne.x - sw.x) / max(size.width, 1), (sw.y - ne.y) / max(size.height, 1))
        zoom = across > 0 ? min(log2(1 / (512 * across)), closest) : closest
    }

    /// Points for one unit.
    private var scale: Double { 512 * exp2(zoom) }

    var middle: Coordinate {
        Coordinate(latitude: atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, longitude: (x - 0.5) * 360)
    }

    /// How far to the right of the middle and below it a place is, points.
    func offset(to place: Coordinate) -> CGPoint {
        let (px, py) = Self.flat(place)
        let (dx, dy, turn) = ((px - x) * scale, (py - y) * scale, -direction * .pi / 180)
        return CGPoint(x: dx * cos(turn) - dy * sin(turn), y: dx * sin(turn) + dy * cos(turn))
    }

    /// With what is `offset` away from the middle in the middle.
    func moved(by offset: CGPoint) -> MapPose {
        let turn = direction * .pi / 180
        var new = self
        new.x += (offset.x * cos(turn) - offset.y * sin(turn)) / scale
        new.y += (offset.x * sin(turn) + offset.y * cos(turn)) / scale
        return new
    }

    /// Metres for each point in the middle.
    var metres: Double { 40_075_016.686 * cos(middle.latitude * .pi / 180) / scale }
}

/// What can be seen of the map between the status bar and the sheet, once it has come to rest.
struct MapSight: Equatable {
    var view: MapPose
    var size: CGSize

    func shows(_ place: Coordinate) -> Bool {
        let offset = view.offset(to: place)
        return abs(offset.x) <= size.width / 2 && abs(offset.y) <= size.height / 2
    }

    /// Less than a point apart: the map has only been somewhere else in between.
    func isAsGoodAs(_ other: MapSight) -> Bool {
        let offset = view.offset(to: other.view.middle)
        return size == other.size && view.direction == other.view.direction && hypot(offset.x, offset.y) < 1
            && abs(view.zoom - other.view.zoom) < 0.005
    }
}

/// The one map under all screens: what is on it and where it is. A screen says that with `onMap`, and only the one that is
/// open is heard.
@MainActor @Observable
final class MapModel {
    /// During a hike the map turns with the hiker, or north stays up. Kept for the next one.
    static let turnsWithMe = Setting<Bool>("turnsWithMe") { true }

    private(set) var scene = MapScene()
    private(set) var camera = MapCamera.free
    /// Where the hiker is. Every screen shows it.
    var place: Coordinate? { didSet { host?.rest() } }
    /// What a tab without a camera of its own shows. Changes when the map comes to rest, never under a finger.
    var sight: MapSight?
    /// The same on every screen, whatever has moved the map there.
    var now: MapSight?
    /// The choice of what kind of map it is lies on the map. The first touch of the map takes it away.
    var isChoosing = false
    /// Where the hiker is lies outside of what can be seen.
    var isPlaceOutOfSight = false
    /// What the scale needs and the compass shows. They follow the map while it moves.
    var direction = 0.0
    var metres = 0.0
    /// So far out that a finger covers many trails, and a tap can only look closer.
    var isFar = true
    /// A finger moved the map away from what the screen is about.
    var isMoved = false

    /// Gets every tap first, with the place and how far a finger is out, m. False when it has no use for it.
    @ObservationIgnored var onPlace: (Coordinate, Double) -> Bool = { _, _ in false }
    /// Tells what was tapped: a trail, or else the bare map and where.
    @ObservationIgnored var onTrail: (Hike.ID) -> Void = { _ in }
    @ObservationIgnored var onBareMap: (Coordinate) -> Void = { _ in }
    /// The screen that is open takes the taps on the bare map. Else one puts everything but the map away.
    @ObservationIgnored var onPick: ((Coordinate) -> Void)?
    /// Moves the map. Set by the map itself.
    @ObservationIgnored weak var host: MapHost?

    func show(_ scene: MapScene, _ camera: MapCamera) {
        if scene != self.scene { self.scene = scene }
        guard camera != self.camera else { return }
        self.camera = camera
        (isMoved, isChoosing) = (false, false)
        host?.follow(camera)
    }

    func turnNorth() { host?.turnNorth() }

    /// The compass during a hike: between north up and the way the hiker walks.
    func turn() {
        // Someone who looks elsewhere stays there.
        if isMoved { return turnNorth() }
        if Self.turnsWithMe.value {
            Self.turnsWithMe.value = false
        } else if abs(direction) > 1 {
            // Turned by hand.
            frameAgain()
        } else {
            Self.turnsWithMe.value = true
        }
    }

    func goToPlace() { if let place { host?.go(to: place) } }
    func go(to area: MapArea) { host?.go(to: area) }
    /// So close that one trail can be told from another.
    func goClose(to place: Coordinate) { host?.go(to: place, zoom: 13.5) }
    /// Before a trail can be tapped. Where the finger covers several, only a part of the way.
    ///
    /// - Returns: False when there is no trail to look at.
    func goCloser(to place: Coordinate, reach: Double, of edition: Edition) -> Bool {
        let marks = edition.hikes.lazy.compactMap(\.mark).filter { place.distance(to: $0) <= reach }
        if let host, host.isVeryFar, marks.prefix(2).count > 1 {
            host.goCloser(to: place)
            return true
        }
        // Here nobody aims well.
        guard let trail = edition.nearestTrail(to: place, within: 2 * reach) else { return false }
        goClose(to: trail.coordinate)
        return true
    }
    /// Nobody has moved the map yet, so it can go where it helps.
    var isUntouched: Bool { host?.isUntouched ?? true }
    /// Back to what the screen is about.
    func frameAgain() {
        isMoved = false
        host?.follow(camera)
    }
}

extension EnvironmentValues {
    /// This screen is the one that is open. Those under it stay as they are.
    @Entry var isOpen = true
}

extension View {
    /// What this screen wants on the map, and where that is.
    func onMap(_ scene: MapScene, _ camera: MapCamera = .free) -> some View {
        modifier(OnMap(scene: scene, camera: camera))
    }
}

private struct OnMap: ViewModifier {
    private struct Wish: Equatable {
        var scene: MapScene
        var camera: MapCamera
        var isOpen: Bool
    }

    let scene: MapScene
    let camera: MapCamera
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen

    func body(content: Content) -> some View {
        content.onChange(of: Wish(scene: scene, camera: camera, isOpen: isOpen), initial: true) {
            if isOpen { model.frame.map.show(scene, camera) }
        }
    }
}
