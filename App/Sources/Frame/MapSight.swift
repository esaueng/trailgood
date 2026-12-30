import CoreGraphics
import Foundation
import TrailKit

/// The state, from its lower left to its upper right corner.
enum Michigan {
    static let sw = Coordinate(latitude: 41.67, longitude: -90.45)
    static let ne = Coordinate(latitude: 48.35, longitude: -82.12)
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

    /// Points for one unit.
    fileprivate var scale: Double { 512 * exp2(zoom) }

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

    /// The nearest look with Michigan in it: all of it at the farthest, and from closer up some part of it. Around it there is
    /// nothing to find, and nobody finds back from there. The same when nothing has to change.
    ///
    /// - Parameters:
    ///   - now: The look it comes from. That can be beyond all this since the sheet went down, and then it may stay as far
    ///     beyond. Else a finger that only touches the map would make it jump.
    ///   - size: What can be seen of the map, points.
    ///   - shift: From the middle of the map to the middle of that.
    ///   - least: The farthest zoom.
    func kept(from now: MapPose, seeing size: CGSize, shift: CGPoint, least: Double) -> MapPose {
        var pose = self
        pose.zoom = max(zoom, min(least, now.zoom))
        var middle = pose.moved(by: shift)
        let (old, was) = (middle, now.moved(by: shift))
        let (sw, ne) = (Self.flat(Michigan.sw), Self.flat(Michigan.ne))
        // This much of what can be seen may lie beyond the state.
        let beyond = 0.6
        func held(_ value: Double, _ was: Double, _ low: Double, _ high: Double, _ size: Double) -> Double {
            func range(_ scale: Double) -> (low: Double, high: Double) {
                let room = min(size * beyond / 2 / scale, (high - low) / 2)
                return (low + room, high - room)
            }
            let (before, after) = (range(now.scale), range(pose.scale))
            let grown = now.scale / pose.scale
            return min(
                max(value, after.low - max(before.low - was, 0) * grown), after.high + max(was - before.high, 0) * grown
            )
        }
        middle.x = held(middle.x, was.x, sw.x, ne.x, size.width)
        middle.y = held(middle.y, was.y, ne.y, sw.y, size.height)
        // The numbers of the camera are never quite the same twice.
        guard hypot(middle.x - old.x, middle.y - old.y) * scale > 0.5 || pose.zoom > zoom + 0.001 else { return self }
        return middle.moved(by: CGPoint(x: -shift.x, y: -shift.y))
    }

    /// How much closer the map is going to be than MapLibre says while two fingers zoom it, in levels. Of what will be seen it
    /// takes two corners, the first and the last, and the box with north up around them. Then it says from how far away all
    /// of that box is seen on the turned map.
    static func closerThanTold(_ size: CGSize, turned: Double) -> Double {
        guard size.width > 0, size.height > 0 else { return 0 }
        let (cosine, sine) = (cos(turned * .pi / 180), sin(turned * .pi / 180))
        let east = abs(size.width * cosine - size.height * sine)
        let south = abs(size.width * sine + size.height * cosine)
        let width = east * abs(cosine) + south * abs(sine)
        let height = east * abs(sine) + south * abs(cosine)
        return log2(max(width / size.width, height / size.height))
    }

    /// So near that the map can go there at once, as it does with a finger. Farther away that would be a jump.
    func isNext(to other: MapPose) -> Bool {
        let way = offset(to: other.middle)
        return hypot(way.x, way.y) < 40 && abs(zoom - other.zoom) < 0.2
    }

    /// Metres for each point in the middle.
    var metres: Double { 40_075_016.686 * cos(middle.latitude * .pi / 180) / scale }
}

/// Two fingers that move apart always turn a little too, and the map would lie askew after every closer look. It turns with
/// them only once they clearly mean it, and from there on.
struct Twist {
    /// Degrees.
    static let least = 20.0

    private(set) var isMeant = false
    private var sum = 0.0

    /// - Parameter degrees: Since the last time.
    mutating func add(_ degrees: Double) {
        sum += degrees
        if abs(sum) >= Self.least { isMeant = true }
    }
}

/// What fingers want of the map in one go. They push, zoom and turn it together, and MapLibre asks for each by itself, as a
/// change of the look that is on the screen. While it does all of it by itself that is the same.
///
/// Every `pivot` stays where it is on the screen, points from the middle of the map.
struct Wishes {
    /// Since the last time, in the flat units of the map.
    private var pushed = CGPoint.zero
    /// How far two fingers have gone together since the last time, points.
    private var slid = CGPoint.zero
    /// How far apart they are is said since they came down, so the last one counts.
    private var zoomed: (zoom: Double, pivot: CGPoint)?
    /// The same for how far they have turned.
    private var turned: (direction: Double, pivot: CGPoint)?

    /// By one finger.
    mutating func push(to wish: MapPose, from now: MapPose) {
        pushed.x += wish.x - now.x
        pushed.y += wish.y - now.y
    }

    mutating func slide(by way: CGPoint) { slid = CGPoint(x: slid.x + way.x, y: slid.y + way.y) }

    mutating func zoom(to zoom: Double, around pivot: CGPoint) { zoomed = (zoom, pivot) }

    mutating func turn(to direction: Double, around pivot: CGPoint) { turned = (direction, pivot) }

    /// The look that all of it leads to.
    /// - Parameter least: The farthest zoom, unless the map is farther out already.
    func look(from now: MapPose, least: Double = -.infinity) -> MapPose {
        var pose = now
        if let zoomed {
            pose = pose.changed(around: zoomed.pivot) { $0.zoom = max(zoomed.zoom, min(least, now.zoom)) }
        }
        pose.x += pushed.x
        pose.y += pushed.y
        pose = pose.moved(by: CGPoint(x: -slid.x, y: -slid.y))
        guard let turned else { return pose }
        return pose.changed(around: turned.pivot) { $0.direction = turned.direction }
    }
}

extension MapPose {
    /// What is `pivot` away from the middle stays there.
    fileprivate func changed(around pivot: CGPoint, _ change: (inout MapPose) -> Void) -> MapPose {
        var pose = moved(by: pivot)
        change(&pose)
        return pose.moved(by: CGPoint(x: -pivot.x, y: -pivot.y))
    }
}

/// What a finger on the map can mean, in points.
enum Finger {
    /// Half of what it covers.
    static let reach = 22.0

    /// How far a line is from it at its nearest. Nil when that is too far to mean it.
    static func away(_ lines: [[CGPoint]], from finger: CGPoint) -> Double? {
        var least = Double.infinity
        for line in lines {
            for (from, to) in zip(line, line.dropFirst()) {
                let (dx, dy) = (to.x - from.x, to.y - from.y)
                let length = dx * dx + dy * dy
                let share =
                    length > 0 ? min(max(((finger.x - from.x) * dx + (finger.y - from.y) * dy) / length, 0), 1) : 0
                least = min(least, hypot(from.x + share * dx - finger.x, from.y + share * dy - finger.y))
            }
        }
        return least <= reach ? least : nil
    }

    /// Boxes that fill the circle around it and have no corner outside, for what the map only finds by boxes.
    static func boxes(around finger: CGPoint) -> [CGRect] {
        stride(from: 9.0, to: 90, by: 18).map { turn in
            let (x, y) = (reach * cos(turn * .pi / 180), reach * sin(turn * .pi / 180))
            return CGRect(x: finger.x - x, y: finger.y - y, width: 2 * x, height: 2 * y)
        }
    }
}

/// What can be seen of the map between the status bar and the sheet, once it has come to rest.
struct MapSight: Equatable {
    var view: MapPose
    var size: CGSize

    func shows(_ place: Coordinate) -> Bool {
        let offset = view.offset(to: place)
        return abs(offset.x) <= size.width / 2 && abs(offset.y) <= size.height / 2
    }

    /// Whether any part of a line can be seen.
    func shows(_ line: [Coordinate]) -> Bool {
        guard var from = line.first.map(view.offset) else { return false }
        for place in line {
            let to = view.offset(to: place)
            if meets(from, to) { return true }
            from = to
        }
        return false
    }

    /// Whether the straight line between two places on the screen comes by.
    private func meets(_ from: CGPoint, _ to: CGPoint) -> Bool {
        // The part of it, from 0 to 1, that is between the left and the right edge and between the upper and the lower one.
        var (first, last) = (0.0, 1.0)
        for (start, way, half) in [(from.x, to.x - from.x, size.width / 2), (from.y, to.y - from.y, size.height / 2)] {
            guard way != 0 else {
                if abs(start) > half { return false }
                continue
            }
            let (one, other) = ((-half - start) / way, (half - start) / way)
            (first, last) = (max(first, min(one, other)), min(last, max(one, other)))
        }
        return first <= last
    }

    /// How far a trail is from the middle at its nearest, points.
    func away(_ lines: [[Coordinate]]) -> Double {
        var least = Double.infinity
        for line in lines {
            guard var from = line.first.map(view.offset) else { continue }
            for place in line {
                let to = view.offset(to: place)
                let (dx, dy) = (to.x - from.x, to.y - from.y)
                let length = dx * dx + dy * dy
                let share = length > 0 ? min(max(-(from.x * dx + from.y * dy) / length, 0), 1) : 0
                least = min(least, hypot(from.x + share * dx, from.y + share * dy))
                from = to
            }
        }
        return least
    }

    /// The corners of the box around it, which is larger when north isn't up.
    var box: (sw: Coordinate, ne: Coordinate) {
        let corners = [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { x, y in
            view.moved(by: CGPoint(x: x * size.width / 2, y: y * size.height / 2)).middle
        }
        let (latitudes, longitudes) = (corners.map(\.latitude), corners.map(\.longitude))
        return (
            Coordinate(latitude: latitudes.min() ?? 0, longitude: longitudes.min() ?? 0),
            Coordinate(latitude: latitudes.max() ?? 0, longitude: longitudes.max() ?? 0)
        )
    }

    /// The trails that are on this part of the map: any part of their lines, wherever their mark is. By the same lines as the
    /// map has, so that both agree. Reads from the disk when it is close, so never on the main thread.
    func trails(of edition: Edition) -> Set<Hike.ID> {
        let (sw, ne) = box
        guard view.zoom < Self.near else { return edition.upClose.trails(from: sw, to: ne, where: shows) }
        return Set(
            edition.upClose.outlines(from: sw, to: ne)
                .filter { $0.mark.map(shows) ?? false || $0.lines.contains(where: shows) }.map(\.id))
    }

    /// From here on 10 m, which an outline can be beside its trail, is more than a point. The map has the exact lines from here
    /// on, less than that away from the outlines, so nobody sees the change.
    static let near = 12.0

    /// Less than a point apart: the map has only been somewhere else in between.
    func isAsGoodAs(_ other: MapSight) -> Bool {
        let offset = view.offset(to: other.view.middle)
        return size == other.size && view.direction == other.view.direction && hypot(offset.x, offset.y) < 1
            && abs(view.zoom - other.view.zoom) < 0.005
    }
}
