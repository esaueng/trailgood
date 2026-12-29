import MapLibre
import TrailKit
import UIKit

/// One kind of thing on the map. It adds its layers whenever the map gets a new style, and from then on only changes what
/// is in them. To put something new on the map, write one of these and add it to `MapHost.parts`.
@MainActor
protocol MapPart: AnyObject {
    func add(to style: MapLayers)
    /// The map is about to get another style. Until `add` nothing may be put on the map or taken off it, not even what was
    /// begun before: MapLibre ends the app for that.
    func styleGoes()
    /// Called on every change of the scene, so it has to look first whether anything is different for it.
    func draw(_ scene: MapScene)
}

extension MapPart {
    func styleGoes() {}
}

/// The style of a map with a place under its names and one over everything.
@MainActor
struct MapLayers {
    let style: MLNStyle
    let isDark: Bool
    /// The first of the map's own names, or nil when it has none.
    private let names: MLNStyleLayer?

    init(_ style: MLNStyle, isDark: Bool) {
        (self.style, self.isDark) = (style, isDark)
        names = style.layers.first { $0 is MLNSymbolStyleLayer && !MapStyle.isHeight($0.identifier) }
    }

    func source(_ id: String, options: [MLNShapeSourceOption: Any]? = nil) -> MLNShapeSource {
        let source = MLNShapeSource(identifier: id, shape: nil, options: options)
        style.addSource(source)
        return source
    }

    func addUnderNames(_ layer: MLNStyleLayer) {
        if let names { style.insertLayer(layer, below: names) } else { style.addLayer(layer) }
    }

    func add(_ layer: MLNStyleLayer) { style.addLayer(layer) }
}

/// Every trail of the state: a dot with its name, and its lines from close up.
final class TrailsPart: MapPart {
    static let tappable: Set<String> = ["trail-dots", "trail-dots-closed", "trail-names", "trail-closed"]
    static let lines: Set<String> = Set(
        ["trails", "trails-near"].flatMap { ["\($0)-line", "\($0)-dots-line", "\($0)-edge"] })

    private var edition: Edition
    private var textSize: UIContentSizeCategory
    private var pins: MLNShapeSource?
    private var groups: MapTryLook?
    private var trails: MLNShapeSource?
    /// Their exact lines, from close up.
    private let tiles: TrailTiles
    private var near: MLNComputedShapeSource?
    private var layers: [MLNVectorStyleLayer] = []
    private var style: MLNStyle?
    private var isDark = false
    private var scene: MapScene.Trails?
    private var drawnPins: [AreaPin] = []
    private var drawnEdition: Int?
    /// What each layer shows of its source, but for the trails a screen draws itself.
    private var rules: [String: NSPredicate] = [:]

    init(_ edition: Edition, textSize: UIContentSizeCategory) {
        (self.edition, self.textSize, tiles) = (edition, textSize, TrailTiles(edition))
    }

    /// Newer trails and closures.
    func use(_ edition: Edition) {
        guard edition.number != self.edition.number else { return }
        self.edition = edition
        tiles.use(edition)
        if let all = MLNCoordinateBounds(around: edition.hikes.lazy.flatMap(\.lines).joined()) { near?.invalidateBounds(all) }
        drawAgain()
    }

    func use(_ textSize: UIContentSizeCategory) {
        guard textSize != self.textSize else { return }
        self.textSize = textSize
        drawnPins = []
        drawAgain()
    }

    private func drawAgain() {
        let now = scene
        scene = nil
        draw(MapScene(trails: now))
    }

    func add(to style: MapLayers) {
        let isDark = style.isDark
        (self.style, self.isDark, layers, rules) = (style.style, isDark, [], [:])
        let (trails, pins) = (style.source("trails"), style.source("trail-pins"))
        (self.trails, self.pins) = (trails, pins)

        let near = tiles.source("trails-near", in: style)
        self.near = near
        addLines("trails", trails, to: style)
        addLines("trails-near", near, to: style)

        for (id, isClosed, color) in [("trail-dots", false, UIColor.lake), ("trail-dots-closed", true, .stop)] {
            let dots = MLNCircleStyleLayer(identifier: id, source: pins)
            rules[id] = NSPredicate(format: "closed == %@", NSNumber(value: isClosed))
            dots.circleColor = NSExpression(forConstantValue: color.side(dark: isDark))
            dots.circleRadius = Self.growing([5: 2, 8: 4, 11: 7])
            dots.circleStrokeColor = NSExpression(forConstantValue: MapLook.edge.side(dark: isDark))
            dots.circleStrokeWidth = Self.growing([5: 0.5, 11: 1.8])
            if MapTry.now != nil { continue }
            style.add(dots)
            layers.append(dots)
        }
        groups = MapTry.now.map { MapTryLook(
                $0, trails, closed: edition.hikes.filter { $0.access.status == .closed }.map(\.id), in: style)
        }

        // Names come where there is room, those of the nearest trails first as they are the first in the data.
        let names = MapLook.words("trail-names", pins, "", dark: isDark)
        names.text = NSExpression(forKeyPath: "name")
        names.textFontSize = NSExpression(forConstantValue: 13)
        names.textRadialOffset = NSExpression(forConstantValue: 0.9)
        names.maximumTextWidth = NSExpression(forConstantValue: 9)
        names.textJustification = NSExpression(forConstantValue: "auto")
        names.minimumZoomLevel = 10
        rules["trail-names"] = NSPredicate(format: "closed == NO")
        style.add(names)
        layers.append(names)

        // A closed one says so in words, and before any name.
        let closed = MapLook.words("trail-closed", pins, "", dark: isDark)
        closed.iconImageName = NSExpression(forKeyPath: "pin")
        closed.iconPadding = NSExpression(forConstantValue: 3)
        closed.textVariableAnchor = nil
        closed.textAnchor = NSExpression(forConstantValue: "top")
        closed.textRadialOffset = nil
        closed.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.4)))
        closed.text = NSExpression(
            forMLNStepping: .zoomLevelVariable, from: NSExpression(forConstantValue: ""),
            stops: NSExpression(forConstantValue: [10: NSExpression(forKeyPath: "name")]))
        closed.textFontSize = NSExpression(forConstantValue: 13)
        closed.maximumTextWidth = NSExpression(forConstantValue: 9)
        closed.textOptional = NSExpression(forConstantValue: true)
        // From farther out the red dots say enough.
        closed.minimumZoomLevel = 8
        rules["trail-closed"] = NSPredicate(format: "closed == YES")
        if MapTry.now != nil { closed.minimumZoomLevel = 9.5 }
        style.add(closed)
        layers.append(closed)

        (drawnPins, drawnEdition) = ([], nil)
        drawAgain()
    }

    /// The outlines, or the exact lines that take their place from close up.
    private func addLines(_ id: String, _ source: MLNSource, to style: MapLayers) {
        let (other, dots) = (MapLook.Line.other, MapLook.Line.otherDots)
        // The edge is the same for all.
        let dotted = MapLook.layers("\(id)-dots", source, dots, dark: style.isDark).suffix(1)
        rules["\(id)-line"] = NSPredicate(format: "private == NO")
        rules["\(id)-dots-line"] = NSPredicate(format: "private == YES")
        for line in MapLook.layers(id, source, other, dark: style.isDark) + dotted {
            if source is MLNComputedShapeSource {
                line.minimumZoomLevel = Float(TrailTiles.early)
                // Not to be seen, and still there: what is hidden isn't fetched.
                line.lineOpacity = NSExpression(
                    forMLNStepping: .zoomLevelVariable, from: NSExpression(forConstantValue: 0.004),
                    stops: NSExpression(forConstantValue: [TrailTiles.near as NSNumber: 1]))
            } else {
                // From farther out they can't be told apart, and there are only dots.
                (line.minimumZoomLevel, line.maximumZoomLevel) = (9.5, Float(TrailTiles.near))
            }
            let width =
                switch line.identifier {
                case "\(id)-edge": other.edge
                case "\(id)-line": other.width
                default: dots.width
                }
            line.lineWidth = Self.growing([10: width * 0.6, 13: width])
            style.addUnderNames(line)
            layers.append(line)
        }
    }

    private static func growing(_ stops: [Int: Double]) -> NSExpression {
        NSExpression(
            forMLNInterpolating: .zoomLevelVariable, curveType: .linear, parameters: nil,
            stops: NSExpression(forConstantValue: stops as [NSNumber: Double]))
    }

    func draw(_ scene: MapScene) {
        guard let pins, let trails, self.scene != scene.trails || drawnEdition == nil else { return }
        let (old, new) = (self.scene, scene.trails)
        self.scene = new
        for layer in layers { layer.isVisible = new != nil }
        guard let new else { return }
        if drawnEdition != edition.number {
            drawnEdition = edition.number
            // Read by MapLibre itself, as making 50,000 lines here would stop the app for a moment.
            Task { [edition] in
                // The map can have a new style by then, such as a dark one, with a source of its own. MapLibre ends the app when
                // anything is changed in a source of the old style.
                if let file = await TrailLines.file(for: edition), edition.number == drawnEdition,
                    trails === self.trails
                {
                    trails.url = file
                }
            }
        }
        if old?.areDotsOnlyFar != new.areDotsOnlyFar {
            for layer in layers where layer is MLNCircleStyleLayer {
                layer.maximumZoomLevel = new.areDotsOnlyFar ? 11.5 : 24
            }
        }
        if old?.without != new.without || old == nil {
            let isElsewhere = NSPredicate(format: "NOT (id IN %@)", Array(new.without))
            // A path that another trail uses too is drawn as the one that is left out.
            let isNoLine = TrailLine.rule(without: new.without)
            for layer in layers {
                let rule = [rules[layer.identifier]].compactMap(\.self)
                let others = layer is MLNLineStyleLayer ? isNoLine : [isElsewhere]
                layer.predicate =
                    new.without.isEmpty
                    ? rule.first : NSCompoundPredicate(andPredicateWithSubpredicates: rule + others)
            }
        }
        drawPins(new.only, in: pins)
    }

    private func drawPins(_ only: Set<Hike.ID>?, in source: MLNShapeSource) {
        let hikes = edition.hikes.filter { only?.contains($0.id) ?? true }
        let now = hikes.compactMap { AreaPin($0) }
        guard now != drawnPins || now.isEmpty else { return }
        drawnPins = now
        let names = Dictionary(hikes.map { ($0.id, $0.name) }) { first, _ in first }
        // Each text size has its own picture: MapLibre crashes when one in use changes its size.
        let sign = "closed-\(textSize.rawValue)"
        if let style, style.image(forName: sign) == nil {
            let traits = UITraitCollection(preferredContentSizeCategory: textSize)
            style.setImage(MapLook.pin("Closed", closed: true, dark: isDark, traits: traits), forName: sign)
        }
        groups?.draw(hikes)
        source.shape = MLNShapeCollectionFeature(
            shapes: now.map { pin in
                let point = MLNPointFeature()
                point.coordinate = pin.place.location
                point.attributes = ["id": pin.id, "closed": pin.isClosed, "name": names[pin.id] ?? "", "pin": sign]
                return point
            })
    }
}

/// The rain map. The trails stay over it, so that one sees what gets wet.
final class RainPart: MapPart {
    private var style: MLNStyle?
    private var drawn: RainPicture?
    /// Takes it off once it has faded out.
    private var leaving: Task<Void, Never>?

    func add(to style: MapLayers) {
        leaving?.cancel()
        self.style = style.style
        // The other parts add their layers after this one, and the rain goes under the first of them.
        if let drawn { Task { [weak self] in if self?.drawn == drawn { self?.show(drawn) } } }
    }

    func styleGoes() {
        leaving?.cancel()
        style = nil
    }

    func draw(_ scene: MapScene) {
        guard drawn != scene.rain else { return }
        drawn = scene.rain
        show(drawn)
    }

    private func show(_ picture: RainPicture?) {
        leaving?.cancel()
        guard let style else { return }
        if picture != nil || UIAccessibility.isReduceMotionEnabled {
            RainLayer.show(picture, in: style, below: style.layer(withIdentifier: "trails-edge"))
        } else {
            RainLayer.fadeOut(in: style)
            leaving = Task {
                try? await Task.sleep(for: .seconds(RainLayer.fade + 0.05))
                if !Task.isCancelled { RainLayer.show(nil, in: style) }
            }
        }
    }
}

/// One hike or route: the walk, what is closed on it, its parking, and where the hiker walked. Loud where the others are
/// quiet.
final class WalkPart: MapPart {
    /// Draws the walk of a hike that was just opened from its beginning to its end.
    private var pen: Pen?
    private var opened: Hike.ID?
    /// Where the walk is on land that may be private.
    private var dots: [[Coordinate]] = []
    private var sources: [String: MLNShapeSource] = [:]
    /// Closed parts once more, over the names. Only there during a hike.
    private var closedOnTop: [MLNLineStyleLayer] = []
    private var drawn: MapScene.Walk?
    private var isOnTrail = false

    func add(to style: MapLayers) {
        let isDark = style.isDark
        sources = [:]
        func source(_ id: String) -> MLNShapeSource {
            let source = style.source(id)
            sources[id] = source
            return source
        }

        // Under the names, so they stay readable. On the trail no name may hide the way back or a closed part.
        let looks: [(String, MapLook.Line)] = [
            ("other", .other), ("other-dots", .otherDots), ("unknown", .unknown), ("walk", .walk), ("walked", .walked),
            // Above it: there and back, the same ground is both.
            ("ahead", .walk), ("walk-dots", .walkDots), ("closed", .closed),
        ]
        for (id, look) in looks {
            for layer in MapLook.layers(id, source(id), look, dark: isDark) { style.addUnderNames(layer) }
        }
        for layer in MapLook.layers("back", source("back"), .back, dark: isDark) { style.add(layer) }
        closedOnTop = sources["closed"].map { MapLook.layers("closed-on-top", $0, .closed, dark: isDark) } ?? []
        for layer in closedOnTop {
            layer.isVisible = isOnTrail
            style.add(layer)
        }

        // It looks like the rest of the walk, so words say which it is.
        style.add(MapLook.words("way-around", source("around"), "Way around", dark: isDark))
        // A short closed stretch is too small to see on a long trail, so each has a sign where there is room.
        style.style.setImage(MapLook.closedSign(dark: isDark), forName: "closed-sign")
        style.add(MapLook.symbols("closed-signs", source("middles"), image: "closed-sign"))
        style.style.setImage(MapLook.parkingSign, forName: "parking-sign")
        style.add(MapLook.symbols("parking-signs", source("parking"), image: "parking-sign"))
        // Where a route begins, and where it ends when that is somewhere else.
        style.add(MapLook.mark("end", source("end"), radius: 7, dark: isDark))
        let start = source("start")
        style.add(MapLook.mark("start", start, radius: 9, dark: isDark))
        style.add(MapLook.words("start-word", start, "Start", dark: isDark))
        let now = drawn
        drawn = nil
        draw(now)
    }

    func draw(_ scene: MapScene) {
        if isOnTrail != scene.isOnTrail {
            isOnTrail = scene.isOnTrail
            for layer in closedOnTop { layer.isVisible = isOnTrail }
        }
        draw(scene.walk)
    }

    private func draw(_ walk: MapScene.Walk?) {
        guard !sources.isEmpty else { return drawn = walk }
        guard drawn != walk else { return }
        let (old, new) = (drawn ?? .init(), walk ?? .init())
        drawn = walk
        // Again when all of the hike is read after its outline, and when newer closures have come.
        if old.hike != new.hike || old.plan?.hike != new.plan?.hike || old.isOver != new.isOver
            || (old.ahead == nil) != (new.ahead == nil)
        {
            drawTrails(new, isNew: new.hike != nil && opened != new.hike?.id)
            opened = new.hike?.id
        }
        if old.back != new.back { sources["back"]?.shape = MapLook.shape([new.back]) }
        if old.ahead != new.ahead {
            sources["ahead"]?.shape = MapLook.shape(new.ahead ?? [])
            if let ahead = new.ahead {
                dots = new.hike?.byLand(ahead).mayBePrivate ?? []
                drawDots()
            }
        }
        // While the hiker walks it only gets longer, so its length tells.
        func points(_ walk: MapScene.Walk) -> Int { walk.walked.reduce(0) { $0 + $1.count } }
        if points(old) != points(new) || new.isOver { sources["walked"]?.shape = MapLook.shape(new.walked) }
    }

    private func drawTrails(_ walk: MapScene.Walk, isNew: Bool) {
        let (hike, plan) = (walk.hike, walk.plan)
        var lines = plan?.drawn ?? hike?.drawn ?? .init()
        if walk.isOver { lines = hike.map { .init($0, other: $0.lines) } ?? .init() }
        // Only what is still to come is loud.
        if let ahead = walk.ahead, let hike {
            let quiet = hike.byLand(lines.walk)
            lines.other += quiet.rest
            lines.otherDots += quiet.mayBePrivate
            lines.walk = []
            lines.walkDots = hike.byLand(ahead).mayBePrivate
        }
        // A route is on trails that are on the map already, each path once.
        if plan != nil || hike?.route != nil { (lines.other, lines.otherDots) = ([], []) }
        dots = lines.walkDots
        for (id, lines) in [
            ("other", lines.other), ("other-dots", lines.otherDots), ("unknown", lines.unknown), ("closed", lines.closed),
        ] {
            sources[id]?.shape = MapLook.shape(lines)
        }
        if isNew { pen?.stop() }
        if isNew, !isOnTrail, !walk.isOver, !UIAccessibility.isReduceMotionEnabled {
            // They would be on the bare map until the line is there.
            sources["walk-dots"]?.shape = nil
            pen = Pen(lines.walk, done: { [weak self] in self?.drawDots() }) { [weak self] in
                self?.sources["walk"]?.shape = MapLook.shape($0)
            }
        } else if let pen, pen.isDrawing {
            // All of the hike has come after its outline.
            pen.lines = lines.walk
        } else {
            sources["walk"]?.shape = MapLook.shape(lines.walk)
            drawDots()
        }
        func show(_ id: String, _ places: [Coordinate?]) {
            sources[id]?.shape = MapLook.points(places.compactMap(\.self))
        }
        let around = walk.isOver ? nil : hike?.lines(.reroute).max { $0.count < $1.count }
        show("around", [around.map { $0[$0.count / 2] }])
        show("middles", lines.closed.map { $0[$0.count / 2] })
        show("parking", hike?.parking.map(\.coordinate) ?? [])
        let route = walk.isOver ? nil : plan?.route ?? hike?.route
        show("start", [route?.line.first])
        show("end", [route?.shape == .oneWay ? route?.line.last : nil])
    }

    private func drawDots() { sources["walk-dots"]?.shape = MapLook.shape(dots) }
}

/// Draws lines once, in as long as the camera needs to get there.
@MainActor
final class Pen {
    private static let time = 0.4

    var lines: [[Coordinate]]
    private(set) var isDrawing = true
    private let draw: ([[Coordinate]]) -> Void
    private let done: () -> Void
    /// So much of them is there already, from 0 to 1.
    private let first: Double
    private var link: CADisplayLink?
    private var began: CFTimeInterval?

    init(
        _ lines: [[Coordinate]], from first: Double = 0, done: @escaping () -> Void = {},
        draw: @escaping ([[Coordinate]]) -> Void
    ) {
        (self.lines, self.first, self.done, self.draw) = (lines, first, done, draw)
        if first == 0 { draw([]) }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let began = began ?? link.timestamp
        self.began = began
        let share = min((link.timestamp - began) / Self.time, 1)
        // Each line from its own beginning. By points, as nobody sees a difference in so short a time.
        let shown = first + (1 - first) * share
        draw(lines.map { Array($0.prefix(share == 1 ? $0.count : max(Int(Double($0.count) * shown), 2))) })
        guard share == 1 else { return }
        stop()
        done()
    }

    func stop() {
        isDrawing = false
        link?.invalidate()
    }
}

/// The dot under the finger on the elevation.
final class SpotPart: MapPart {
    private var source: MLNShapeSource?
    private var drawn: Coordinate?

    func add(to style: MapLayers) {
        let source = style.source("spot")
        style.add(MapLook.mark("spot", source, radius: 7, dark: style.isDark))
        source.shape = drawn.map { MapLook.points([$0]) }
        self.source = source
    }

    func draw(_ scene: MapScene) {
        guard drawn != scene.spot else { return }
        drawn = scene.spot
        source?.shape = drawn.map { MapLook.points([$0]) }
    }
}

/// Nothing to see: it takes the room of the scale and of the credit, so that no name lies under them.
final class QuietPart: MapPart {
    private var source: MLNShapeSource?
    private(set) var places: [Coordinate] = []

    func add(to style: MapLayers) {
        let source = style.source("quiet")
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 126, height: 24)).image { _ in }
        style.style.setImage(blank, forName: "quiet")
        let layer = MapLook.symbols("quiet", source, image: "quiet")
        layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
        // On top, as the map gives the room to the upper layers first.
        style.add(layer)
        source.shape = MapLook.points(places)
        self.source = source
    }

    func draw(_ scene: MapScene) {}

    func move(to new: [Coordinate]) {
        guard new != places else { return }
        places = new
        source?.shape = MapLook.points(new)
    }
}
