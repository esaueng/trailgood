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

/// Every trail of the state: its line, and from close up its name. What is closed is a line of its own, as quiet as the
/// others: the list and the page of the trail say it in words.
final class TrailsPart: MapPart {
    /// The first of its layers. What is to lie under all trails goes below it.
    static let first = "trails-far-line"
    static let lines: Set<String> = Set(
        ["trails-far-line", "trails-far-closed-line", "trails-short-line", "trails-short-closed-line"]
            + ["trails", "trails-near"].flatMap { id in
                ["\(id)-edge"] + TrailLook.near.map { "\(id)\($0.part)-line" }
            })
    static let names: Set<String> = ["trail-names"]

    private var edition: Edition
    private var pins: MLNShapeSource?
    private var trails: MLNShapeSource?
    /// Their exact lines, from close up.
    private let tiles: TrailTiles
    private var near: MLNComputedShapeSource?
    private var layers: [MLNVectorStyleLayer] = []
    /// The dashed ones, whose place the exact lines take.
    private var outlines: [MLNLineStyleLayer] = []
    private var scene: MapScene.Trails?
    private var drawnPins: [AreaPin] = []
    /// Whose lines are on the map: of which edition, and of which trails.
    private var drawnLines: (edition: Int, only: Set<Hike.ID>?)?
    private var drawing: Task<Void, Never>?
    /// What each layer shows of its source, but for the trails a screen draws itself.
    private var rules: [String: NSPredicate] = [:]

    init(_ edition: Edition) { (self.edition, tiles) = (edition, TrailTiles(edition)) }

    /// Newer trails and closures.
    func use(_ edition: Edition) {
        guard edition.number != self.edition.number else { return }
        self.edition = edition
        drawAgain()
    }

    /// Whether the exact lines are on the screen. They are read from the disk, and that can take longer than two fingers need
    /// to come this close: all trails were gone until then.
    var isExact = false {
        didSet {
            guard isExact != oldValue else { return }
            for line in outlines { line.lineOpacity = Self.opacity(TrailLook.dashed.steps(isWaiting: !isExact)) }
        }
    }

    private func drawAgain() {
        let now = scene
        scene = nil
        draw(MapScene(trails: now))
    }

    /// Nobody may change a layer of a style that is gone.
    func styleGoes() { (outlines, isExact) = ([], false) }

    func add(to style: MapLayers) {
        (layers, outlines, rules, isExact) = ([], [], [:], false)
        let (trails, pins) = (style.source("trails"), style.source("trail-pins"))
        let near = tiles.source("trails-near", in: style)
        (self.trails, self.pins, self.near) = (trails, pins, near)
        addFarLines(trails, to: style)
        addLines("trails", trails, to: style)
        addLines("trails-near", near, to: style)

        // Names come where there is room, those of the nearest trails first as they are the first in the data.
        let names = MapLook.words("trail-names", pins, "", dark: style.isDark)
        names.text = NSExpression(
            format: "mgl_attributed:(%@, %@)", MLNAttributedExpression(NSExpression(forKeyPath: "name")),
            MLNAttributedExpression(NSExpression(forKeyPath: "state"), fontNames: nil, fontScale: 0.85))
        names.textFontSize = NSExpression(forConstantValue: 13)
        names.textRadialOffset = NSExpression(forConstantValue: 0.7)
        names.maximumTextWidth = NSExpression(forConstantValue: 9)
        names.textJustification = NSExpression(forConstantValue: "auto")
        names.minimumZoomLevel = 10
        style.add(names)
        layers.append(names)

        (drawnPins, drawnLines) = ([], nil)
        drawAgain()
    }

    /// Hair-thin and without dashes, so that they show the shape of the state and hide nothing.
    private func addFarLines(_ source: MLNSource, to style: MapLayers) {
        func add(_ id: String, only: String = "", _ span: TrailLook.Span, _ width: NSExpression) {
            for look in TrailLook.far {
                // Its edge would be as wide as the gaps between the trails.
                var line = look.line
                (line.edge, line.dash) = (0, [])
                let layer = MapLook.layers(id + look.part, source, line, dark: style.isDark)[0]
                layer.lineWidth = width
                show(layer, span)
                self.add(layer, NSPredicate(format: look.rule + only), to: style)
            }
        }
        add("trails-far", TrailLook.whole, Self.growing([4: 0.7, 7: 1.1, 9: 1.5]))
        // One dash and a gap can be all of a short trail. Whole it is seen, and still a line and not a dot.
        add(
            "trails-short", only: " AND short == YES AND private == NO", TrailLook.dashed,
            Self.growing([9: 2, 12: 2.4]))
    }

    /// The outlines, or the exact lines that take their place from close up.
    private func addLines(_ id: String, _ source: MLNSource, to style: MapLayers) {
        let isNear = source is MLNComputedShapeSource
        let long = isNear ? "" : " AND (short == NO OR private == YES)"
        let lines = TrailLook.near.map { look in
            (look.line, look.rule + long, MapLook.layers(id + look.part, source, look.line, dark: style.isDark))
        }
        // The edge is the same for all, and under all of them.
        let edge = (MapLine.other, isNear ? nil : "short == NO OR private == YES", [lines[0].2[0]])
        for (look, rule, layers) in [edge] + lines.map({ ($0, $1, $2.suffix(1)) }) {
            for line in layers {
                if isNear {
                    line.minimumZoomLevel = Float(TrailTiles.early)
                    // Not to be seen, and still there: what is hidden isn't fetched.
                    line.lineOpacity = NSExpression(
                        forMLNStepping: .zoomLevelVariable, from: NSExpression(forConstantValue: 0.004),
                        stops: NSExpression(forConstantValue: [TrailTiles.near as NSNumber: 1]))
                } else {
                    show(line, TrailLook.dashed)
                }
                line.lineWidth =
                    line.identifier.hasSuffix("-edge")
                    ? Self.growing([9: look.edge * 0.3, 13: look.edge])
                    : Self.growing([9: look.width * 0.6, 11: look.width * 0.8, 13: look.width])
                add(line, rule.map { NSPredicate(format: $0) }, to: style)
            }
        }
    }

    private func add(_ layer: MLNVectorStyleLayer, _ rule: NSPredicate?, to style: MapLayers) {
        rules[layer.identifier] = rule
        layer.predicate = rule
        style.addUnderNames(layer)
        layers.append(layer)
    }

    private func show(_ line: MLNLineStyleLayer, _ span: TrailLook.Span) {
        (line.minimumZoomLevel, line.maximumZoomLevel) = (
            Float(span.inTiles.lowerBound), Float(span.inTiles.upperBound)
        )
        let isOutline = span.to == TrailTiles.near
        line.lineOpacity = Self.opacity(span.steps(isWaiting: isOutline))
        if isOutline { outlines.append(line) }
    }

    private static func opacity(_ steps: [Double: Double]) -> NSExpression {
        NSExpression(
            forMLNStepping: .zoomLevelVariable, from: NSExpression(forConstantValue: steps[0]),
            stops: NSExpression(forConstantValue: steps as [NSNumber: Double]))
    }

    private static func growing(_ stops: [Int: Double]) -> NSExpression {
        NSExpression(
            forMLNInterpolating: .zoomLevelVariable, curveType: .linear, parameters: nil,
            stops: NSExpression(forConstantValue: stops as [NSNumber: Double]))
    }

    func draw(_ scene: MapScene) {
        guard let pins, self.scene != scene.trails || drawnLines == nil else { return }
        let (old, new) = (self.scene, scene.trails)
        self.scene = new
        for layer in layers { layer.isVisible = new != nil }
        guard let new else { return }
        drawLines(of: new.only)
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

    private func drawLines(of only: Set<Hike.ID>?) {
        guard let trails, let near, drawnLines == nil || drawnLines! != (edition.number, only) else { return }
        let isFirst = drawnLines == nil
        drawnLines = (edition.number, only)
        tiles.use(edition, only: only)
        // Else MapLibre hasn't asked for any yet.
        if !isFirst, let all = MLNCoordinateBounds(around: edition.hikes.lazy.flatMap(\.lines).joined()) {
            near.invalidateBounds(all)
        }
        drawing?.cancel()
        let turn = TrailLines.shared.next()
        // Read by MapLibre itself, as making 50,000 lines here would stop the app for a moment.
        drawing = Task { [edition] in
            // The map can have a new style by then, such as a dark one, with a source of its own. MapLibre ends the app when
            // anything is changed in a source of the old style.
            guard let file = await TrailLines.shared.file(for: edition, only: only, turn: turn), !Task.isCancelled,
                trails === self.trails
            else { return }
            TrailLines.shared.use(file)
            trails.url = file
        }
    }

    private func drawPins(_ only: Set<Hike.ID>?, in source: MLNShapeSource) {
        let hikes = edition.hikes.filter { only?.contains($0.id) ?? true }
        let now = hikes.compactMap { AreaPin($0) }
        guard now != drawnPins || now.isEmpty else { return }
        drawnPins = now
        let names = Dictionary(hikes.map { ($0.id, $0.name) }) { first, _ in first }
        source.shape = MLNShapeCollectionFeature(
            shapes: now.map { pin in
                let point = MLNPointFeature()
                point.coordinate = pin.place.location
                let state = pin.isClosed ? "\nclosed" : pin.isPartlyClosed ? "\npartly closed" : ""
                point.attributes = ["id": pin.id, "name": names[pin.id] ?? "", "state": state]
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
            RainLayer.show(picture, in: style, below: style.layer(withIdentifier: TrailsPart.first))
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
            || (old.ahead == nil) != (new.ahead == nil) || old.closedByOthers != new.closedByOthers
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
        if !walk.isOver { lines.closedByOthers = walk.closedByOthers }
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
            ("other", lines.other), ("other-dots", lines.otherDots), ("unknown", lines.unknown),
            ("closed", lines.closed + lines.closedByOthers),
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
        show("middles", lines.signs.map { $0[$0.count / 2] })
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
    struct Spot: Equatable {
        let place: Coordinate
        /// Its picture is made for this size, so it only grows in steps.
        let width, height: Int

        init(place: Coordinate, size: CGSize) {
            self.place = place
            (width, height) = (Int((size.width / 8).rounded(.up)) * 8, Int((size.height / 8).rounded(.up)) * 8)
        }

        var image: String { "quiet-\(width)-\(height)" }
    }

    private var style: MLNStyle?
    private var source: MLNShapeSource?
    private(set) var spots: [MapModel.SmallPrint: Spot] = [:]

    func add(to style: MapLayers) {
        let source = style.source("quiet")
        let layer = MapLook.symbols("quiet", source, image: "")
        layer.iconImageName = NSExpression(forKeyPath: "image")
        layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
        // On top, as the map gives the room to the upper layers first.
        style.add(layer)
        (self.style, self.source) = (style.style, source)
        show()
    }

    func styleGoes() { (style, source) = (nil, nil) }

    func draw(_ scene: MapScene) {}

    func move(to new: [MapModel.SmallPrint: Spot]) {
        guard new != spots else { return }
        spots = new
        show()
    }

    private func show() {
        guard let style, let source else { return }
        for spot in spots.values where style.image(forName: spot.image) == nil {
            let blank = UIGraphicsImageRenderer(size: CGSize(width: spot.width, height: spot.height)).image { _ in }
            style.setImage(blank, forName: spot.image)
        }
        source.shape = MLNShapeCollectionFeature(
            shapes: spots.values.map { spot in
                let point = MLNPointFeature()
                point.coordinate = spot.place.location
                point.attributes = ["image": spot.image]
                return point
            })
    }
}
