import MapLibre
import SwiftUI
import TrailKit

/// The map under all screens. There is one, made once: a new one would take a moment to show anything.
struct TheMap: UIViewRepresentable {
    let map: MapModel
    let sheet: SheetModel
    let edition: Edition
    let ground: Ground
    /// What of the map something else covers for good, but for the sheet: the status bar and the bar.
    let covered: UIEdgeInsets
    let scene: MapScene
    let place: Coordinate?
    let kind: MapKind
    let isMetric: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> MapHost {
        MapHost(map, sheet, edition: edition)
    }

    func makeUIView(context: Context) -> SizedMapView {
        let host = context.coordinator
        host.use(kind)
        let style = host.styleURL(of: ground, dark: colorScheme == .dark, isMetric: isMetric)
        let view = SizedMapView(frame: .zero, styleURL: style)
        host.take(view)
        return view
    }

    func updateUIView(_ view: SizedMapView, context: Context) {
        let host = context.coordinator
        host.isCalm = reduceMotion
        host.covered = covered
        host.use(kind)
        host.useStyle(of: ground, dark: colorScheme == .dark, isMetric: isMetric)
        host.use(edition)
        host.draw(scene, place: place)
        host.begin()
    }
}

@MainActor
final class MapHost: NSObject, @preconcurrency MLNMapViewDelegate {
    /// Farther out than this a finger covers many trails, and a tap looks closer.
    private static let near = 9.0
    /// As far out as this, m for each point, trails can't be told apart.
    private static let far = 20.0
    /// How long the map glides, s.
    private static let glide = 0.4
    /// And after a flick to the edge of what there is, s.
    private static let slide = 0.6

    private let map: MapModel
    private let sheet: SheetModel
    private weak var view: SizedMapView?
    private var isDark = false
    private var isMetric = false
    private var ground: Ground?
    private var kind = MapKind.map
    var isCalm = false
    var covered = UIEdgeInsets.zero {
        didSet {
            guard covered != oldValue else { return }
            rest()
            // Under a band that has come or gone.
            if covered.top != oldValue.top { stayWithMe() }
        }
    }

    let trails: TrailsPart
    private let photos = PhotosPart()
    private let trailPhotos = TrailPhotosPart()
    private let quiet = QuietPart()
    private var makingRoom: Task<Void, Never>?
    /// From the bottom to the top.
    private let parts: [any MapPart]
    private var me: MLNShapeSource?
    private var drawnPlace: Coordinate?
    /// Where the hiker is during a hike. MapLibre keeps the map with them.
    private let location = GivenLocation()
    /// How often the map has set off to the hiker. Only the last time counts.
    private var tracks = 0
    /// The names of the map itself and of the trails that are smaller at home than on the trail.
    private var smallNames: [(layer: MLNSymbolStyleLayer, size: Double)] = []
    private var hasLargeNames = false

    /// Where the hiker left the map before a screen moved it.
    private var kept: MapPose?
    /// On its way back there. Until it is, nothing it shows counts, so that the list on Find stays as it was.
    private var returning: MapPose?
    private var isReturning: Bool { returning != nil }
    /// The map shows what it does by itself, and so goes to the hiker once it is known where they are.
    private(set) var isUntouched = true
    private var begun: (size: CGSize, hasPlace: Bool)?
    /// How much of the map the sheet covered when it last came to rest.
    private var sheetCover: Double?
    /// What the map went to last, until a finger moves it.
    private var goal: Coordinate?
    /// Where a glide ends. A sheet that settles twice in a row would otherwise move the map from halfway there.
    private var target: MapPose?
    /// After a flick MapLibre still says that it is the finger that moves the map.
    private var isSettingOff = false
    /// How often the map was moved: only the end of the last glide counts.
    private var moves = 0

    init(_ map: MapModel, _ sheet: SheetModel, edition: Edition) {
        (self.map, self.sheet) = (map, sheet)
        self.edition = edition
        trails = TrailsPart(edition)
        parts = [
            RainPart(), RegionsPart(), trailPhotos, trails, RoutesPart(), WalkPart(), SendPart(), DrawPart(),
            SpotPart(), photos, quiet,
        ]
        super.init()
        map.host = self
        sheet.onSettle = { [weak self] in self?.sheetSettled() }
    }

    private var edition: Edition

    func use(_ edition: Edition) {
        self.edition = edition
        trails.use(edition)
    }

    func take(_ view: SizedMapView) {
        self.view = view
        view.delegate = self
        view.setUp()
        view.compassView.isHidden = true
        // Farther out than it ever goes. MapLibre says of no zoom that it is less than this, also when it is wrong about a map
        // that is turned (`closerThanTold`).
        view.minimumZoomLevel = Self.farthest - 2
        view.allowsTilting = false
        view.locationManager = location
        view.onResize = { [weak self] _ in self?.begin() }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap))
        for other in view.gestureRecognizers ?? [] where other is UITapGestureRecognizer { tap.require(toFail: other) }
        view.addGestureRecognizer(tap)
    }

    // MARK: Its look

    /// Also when the map of a region has come or is deleted: it changes in place.
    func useStyle(of ground: Ground, dark: Bool, isMetric: Bool) {
        guard isDark != dark || self.ground != ground || self.isMetric != isMetric else { return }
        for part in parts { part.styleGoes() }
        view?.styleURL = styleURL(of: ground, dark: dark, isMetric: isMetric)
    }

    func styleURL(of ground: Ground, dark: Bool, isMetric: Bool) -> URL? {
        (isDark, self.isMetric, self.ground, me) = (dark, isMetric, ground, nil)
        return MapStyle.url(of: ground, dark: dark, isMetric: isMetric, isMountain: kind == .mountain)
    }

    /// Both kinds are in the style, so the map stays as it is, and only what is different comes or goes.
    func use(_ kind: MapKind) {
        guard kind != self.kind else { return }
        self.kind = kind
        // Else it is still being loaded.
        if me != nil, let style = view?.style { show(kind, in: style) }
    }

    private func show(_ kind: MapKind, in style: MLNStyle) {
        for layer in style.layers {
            if MapStyle.isMountain(layer.identifier) { layer.isVisible = kind == .mountain }
            if MapStyle.isPlain(layer.identifier) { layer.isVisible = kind != .mountain }
        }
    }

    func mapView(_ view: MLNMapView, didFinishLoading style: MLNStyle) {
        style.setImage(MapLook.peakSign(dark: isDark), forName: "peak")
        show(kind, in: style)
        let layers = MapLayers(style, isDark: isDark)
        for part in parts { part.add(to: layers) }
        let me = layers.source("me")
        layers.add(MapLook.dot(me))
        (self.me, drawnPlace) = (me, nil)
        hasLargeNames = false
        smallNames = style.layers.compactMap { layer in
            guard let layer = layer as? MLNSymbolStyleLayer, let size = layer.textFontSize,
                size.expressionType == .constantValue, let size = (size.constantValue as? NSNumber)?.doubleValue,
                size < Self.onTrail
            else { return nil }
            return (layer, size)
        }
        draw(map.scene, place: map.place)
    }

    /// How large names are at least, to be read while walking.
    private static let onTrail = 14.0

    func draw(_ scene: MapScene, place: Coordinate?) {
        if scene.you != location.me { location.me = scene.you }
        if let view, view.showsUserLocation != (scene.you != nil) { view.showsUserLocation = scene.you != nil }
        guard let me else { return }
        for part in parts { part.draw(scene) }
        if hasLargeNames != scene.isOnTrail {
            hasLargeNames = scene.isOnTrail
            for (layer, size) in smallNames {
                layer.textFontSize = NSExpression(forConstantValue: hasLargeNames ? Self.onTrail : size)
            }
        }
        // During a hike there is only the one that follows it.
        let place = scene.isOnTrail ? nil : place
        guard place != drawnPlace else { return }
        drawnPlace = place
        me.shape = place.map { MapLook.points([$0]) }
    }

    // MARK: Where it is

    /// As the camera is without the parts that are covered.
    private var pose: MapPose? {
        view.map {
            let middle = $0.centerCoordinate
            return MapPose(
                middle: Coordinate(latitude: middle.latitude, longitude: middle.longitude), zoom: $0.zoomLevel,
                direction: $0.direction)
        }
    }

    /// The part that can be seen, once the sheet is at rest. A sheet at its tallest covers what it did at half, as nobody
    /// looks at the map then.
    private var seen: CGRect {
        guard let view else { return .zero }
        let low = max(coverOfSheet, covered.bottom)
        return view.bounds.inset(by: UIEdgeInsets(top: covered.top, left: 0, bottom: low, right: 0))
    }

    private var coverOfSheet: Double { sheet.heights[min(sheet.stop, .half)] }

    /// From the middle of the map to the middle of what can be seen of it.
    private var shift: CGPoint {
        guard let view else { return .zero }
        return CGPoint(x: seen.midX - view.bounds.midX, y: seen.midY - view.bounds.midY)
    }

    private func move(to pose: MapPose, animated: Bool = true, then: (() -> Void)? = nil) {
        guard let view else { return }
        guard animated, !isCalm, view.style != nil else {
            moves += 1
            target = nil
            view.setCenter(pose.middle.location, zoomLevel: pose.zoom, direction: pose.direction, animated: false)
            then?()
            return
        }
        glide(to: pose, for: Self.glide, CAMediaTimingFunction(name: .easeInEaseOut), then: then)
    }

    private func glide(
        to pose: MapPose, for time: Double, _ curve: CAMediaTimingFunction, then: (() -> Void)? = nil
    ) {
        guard let view else { return }
        moves += 1
        let (move, center) = (moves, pose.middle.location)
        target = pose
        let camera = MLNMapCamera(
            lookingAtCenter: center,
            altitude: MLNAltitudeForZoomLevel(pose.zoom, 0, center.latitude, view.bounds.size), pitch: 0,
            heading: pose.direction)
        isSettingOff = true
        view.setCamera(camera, withDuration: time, animationTimingFunction: curve) { [weak self] in
            if self?.moves == move { self?.target = nil }
            then?()
        }
        isSettingOff = false
    }

    /// All of `area` in what can be seen, with room around it for the names and the buttons.
    private func pose(around area: MapArea, closest: Double = 15.5) -> MapPose {
        let room = seen.insetBy(dx: 46, dy: 0).inset(by: UIEdgeInsets(top: 34, left: 0, bottom: 52, right: 0))
        var pose = MapPose(area, in: CGSize(width: max(room.width, 60), height: max(room.height, 60)), closest: closest)
        pose.zoom = max(pose.zoom, Self.farthest)
        guard let view else { return pose }
        return pose.moved(by: CGPoint(x: view.bounds.midX - room.midX, y: view.bounds.midY - room.midY))
    }

    /// What the map shows first: the hiker and the nearest hikes, or all of Michigan.
    func begin() {
        guard let view, view.laidOutSize.width > 0, sheet.heights.tall > 0 else { return }
        let now = (size: view.laidOutSize, hasPlace: map.place != nil)
        if let begun, begun == now { return }
        let isFirst = begun == nil
        begun = now
        sheetCover = sheetCover ?? coverOfSheet
        guard isUntouched, isFirst || map.camera == .free,
            let bounds = MLNCoordinateBounds.near(map.place, of: edition.hikes)
        else { return }
        move(to: pose(around: MapArea(bounds), closest: 13), animated: !isFirst)
        if isFirst {
            rest()
            // The app was opened in the middle of a hike.
            if map.camera != .free { follow(map.camera) }
        }
    }

    func follow(_ camera: MapCamera) {
        // The app can open in the middle of a hike. Until the map has its size there is no middle to put anything in, and
        // `begin` comes back here then.
        guard view != nil, begun != nil else { return }
        switch camera {
        case .here: break
        case .free:
            letGo()
            // The sheet may have moved meanwhile, without the map.
            guard let kept else { return sheetSettled() }
            self.kept = nil
            returning = kept
            move(to: kept) { [weak self] in
                self?.returning = nil
                self?.rest()
            }
        case .around(let area):
            // Opened again on the way back, it is still that place to go back to.
            // Not where it glides to: the sheet of the new screen may have begun to move it already.
            if kept == nil { kept = returning ?? pose }
            returning = nil
            letGo()
            move(to: pose(around: area))
        case .following:
            if kept == nil { kept = returning ?? pose }
            returning = nil
            goToMe(closer: true)
        }
    }

    // MARK: With the hiker

    /// Glides to the hiker, and from then on the map stays with them.
    /// - Parameter closer: So close that the trail around them can be followed. Otherwise as close as it is.
    private func goToMe(closer: Bool) {
        guard let view, case .following(let turns) = map.camera, let you = map.scene.you else { return }
        // Still on its way, the map isn't as close yet as it is going to be.
        let now = target?.zoom ?? view.zoomLevel
        letGo()
        if location.me != you { location.me = you }
        let zoom = closer && now < 14 ? 15.4 : now
        let new = MapPose(middle: you.place, zoom: zoom, direction: turns ? you.facing ?? view.direction : 0)
        let track = tracks
        move(to: new.moved(by: CGPoint(x: view.bounds.midX - anchor.x, y: view.bounds.midY - anchor.y))) {
            [weak self] in
            guard let self, track == tracks else { return }
            view.setUserTrackingMode(turns ? .followWithCourse : .follow, animated: false, completionHandler: nil)
            // Enough for the pace of someone on foot. More would only cost battery.
            view.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: 60)
        }
    }

    private func letGo() {
        tracks += 1
        view?.setUserTrackingMode(.none, animated: false, completionHandler: nil)
        view?.preferredFramesPerSecond = .default
    }

    /// The part of the map that can be seen is another one now.
    private func stayWithMe() { if map.camera.isFollowing, !map.isMoved, begun != nil { goToMe(closer: false) } }

    /// Where the hiker is on the screen. With the way they walk up there is more of the map ahead of them than behind.
    private var anchor: CGPoint {
        guard case .following(turns: true) = map.camera else { return CGPoint(x: seen.midX, y: seen.midY) }
        return CGPoint(x: seen.midX, y: seen.minY + seen.height * 0.66)
    }

    func mapViewUserLocationAnchorPoint(_ view: MLNMapView) -> CGPoint { anchor }

    func mapView(_ view: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
        annotation is MLNUserLocation ? YouView(annotation: annotation, reuseIdentifier: "you") : nil
    }

    func go(to area: MapArea) {
        isUntouched = false
        move(to: pose(around: area, closest: 13))
    }

    func go(to place: Coordinate, zoom: Double = 11.6) {
        (isUntouched, goal) = (false, place)
        guard let view else { return }
        let new = MapPose(middle: place, zoom: max(view.zoomLevel, zoom), direction: view.direction)
        move(to: new.moved(by: CGPoint(x: -shift.x, y: -shift.y)))
    }

    func turnNorth() {
        guard let pose, pose.direction != 0 else { return }
        // Around the middle of what can be seen.
        var new = pose.moved(by: shift)
        new.direction = 0
        move(to: new.moved(by: CGPoint(x: -shift.x, y: -shift.y)))
    }

    /// What was in the middle of what can be seen stays there, or all of what the screen is about is shown again.
    private func sheetSettled() {
        // What was tapped is drawn a moment later.
        if map.camera == .here {
            Task { [weak self] in self?.uncover() }
            return
        }
        let (old, new) = (sheetCover ?? coverOfSheet, coverOfSheet)
        sheetCover = new
        // On its way back the map goes to where it was with the sheet as it is now.
        guard old != new, begun != nil, !isReturning else { return }
        if case .around(let area) = map.camera, !map.isMoved { return move(to: pose(around: area)) }
        if map.camera.isFollowing { return map.isMoved ? rest() : stayWithMe() }
        let (was, now) = (max(old, covered.bottom), max(new, covered.bottom))
        guard map.camera == .free, kept == nil, let pose = target ?? pose else { return rest() }
        move(to: pose.moved(by: CGPoint(x: 0, y: (now - was) / 2)))
    }

    /// A sheet that grows with its words can cover the end of the route, or the trail to begin with. The map moves only as
    /// far as it has to.
    private func uncover() {
        guard let view, map.camera == .here, let end = map.scene.drawing?.stops.last ?? goal,
            let pose = target ?? pose
        else { return }
        let y = view.bounds.midY + pose.offset(to: end).y
        let lowest = seen.maxY - 50
        guard y > lowest, y < view.bounds.maxY else { return }
        move(to: pose.moved(by: CGPoint(x: 0, y: y - lowest)))
    }

    // MARK: What it tells

    private static let gestures: MLNCameraChangeReason = [
        .gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureRotate,
    ]

    /// All of Michigan fits on a small phone.
    private static let farthest = 4.0

    /// What the fingers want that the map may not do by itself, as it would go too far.
    private var held: Wishes?

    /// As near to it as the map may go: with Michigan in sight, and no farther out than a little more than all of it.
    private func best(of wishes: Wishes, from now: MapPose) -> MapPose {
        let all = pose(around: MapArea(MLNCoordinateBounds(sw: Michigan.sw.location, ne: Michigan.ne.location)))
        let least = max(all.zoom - 0.15, Self.farthest)
        return wishes.look(from: now, least: least).kept(from: now, seeing: seen.size, shift: shift, least: least)
    }

    /// How close the fingers want it. Of a zoom MapLibre says a middle that is none: as if the fingers were always around the
    /// middle of the screen.
    private func zoom(of new: MLNMapCamera, from old: MLNMapCamera) -> Double {
        guard let view, new.altitude != old.altitude else { return view?.zoomLevel ?? 0 }
        return MLNZoomLevelForAltitude(new.altitude, 0, new.centerCoordinate.latitude, view.bounds.size)
            + MapPose.closerThanTold(view.bounds.size, turned: new.heading)
    }

    func mapView(
        _ view: MLNMapView, shouldChangeFrom old: MLNMapCamera, to new: MLNMapCamera, reason: MLNCameraChangeReason
    ) -> Bool {
        guard !reason.isDisjoint(with: Self.gestures), let now = pose else { return true }
        // `reason` doesn't tell what is asked now: it has all that the fingers have done since they came down.
        var wishes = held ?? Wishes()
        if abs(remainder(new.heading - now.direction, 360)) > 1e-6 {
            wishes.turn(to: new.heading, around: view.pivot)
        } else if let slide = self.view?.slide {
            wishes.slide(by: slide)
            wishes.zoom(to: zoom(of: new, from: old), around: view.pivot)
        } else if new.altitude != old.altitude {
            wishes.zoom(to: zoom(of: new, from: old), around: view.pivot)
        } else {
            let middle = Coordinate(
                latitude: new.centerCoordinate.latitude, longitude: new.centerCoordinate.longitude)
            wishes.push(to: MapPose(middle: middle, zoom: now.zoom, direction: now.direction), from: now)
        }
        // Once it has kept one of them from the map, all go the same way.
        guard best(of: wishes, from: now) != wishes.look(from: now) || held != nil else { return true }
        // As far as it can go in the direction of the finger, and not stopped dead.
        for case let pan as UIPanGestureRecognizer in view.gestureRecognizers ?? [] where pan.state == .changed {
            // Else what it has moved so far would count again.
            pan.setTranslation(.zero, in: view)
        }
        if held == nil { Task { [weak self] in self?.goAsFarAsItCan() } }
        held = wishes
        return false
    }

    /// Right after MapLibre's own move. A flick that isn't allowed never comes to rest for it, and the map would stay without
    /// its new tiles and names: only another move ends it, so there is always one, of nothing to be seen.
    private func goAsFarAsItCan() {
        guard let view, let pose, let wishes = held else { return }
        held = nil
        let best = best(of: wishes, from: pose)
        // Under a finger it goes as far as the finger does. A flick would go a long way beyond, and the map runs out at the
        // edge as it does anywhere else. That is no motion of its own, so it does with Reduce Motion too.
        let isAtOnce = view.isTouched || pose.isNext(to: best)
        let zoom = best.zoom + (abs(best.zoom - view.zoomLevel) < 1e-5 ? 1e-4 : 0)
        if view.userTrackingMode != .none {
            // Closer or turned, it is still with the hiker. Any other way MapLibre lets go of them.
            view.setZoomLevel(zoom, animated: !isAtOnce)
            // Told the direction it has, it no longer turns with the way they walk.
            if abs(remainder(best.direction - pose.direction, 360)) > 1e-6 {
                view.setDirection(best.direction, animated: false)
            }
        } else if isAtOnce {
            view.setCenter(best.middle.location, zoomLevel: zoom, direction: best.direction, animated: false)
        } else {
            glide(to: best, for: Self.slide, CAMediaTimingFunction(controlPoints: 0, 0, 0.25, 1))
        }
    }

    func mapView(_ view: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        guard !isSettingOff, !reason.isDisjoint(with: Self.gestures) else { return }
        if map.isChoosing { Task { map.isChoosing = false } }
        // Whoever moves the map is done with typing.
        view.window?.endEditing(true)
        (isUntouched, returning, goal, target) = (false, nil, nil, nil)
        if map.camera.isFollowing {
            // Under a finger it is as smooth as it can be.
            view.preferredFramesPerSecond = .default
            // Closer or turned, it is still with the hiker.
            guard reason.contains(.gesturePan) else { return }
            letGo()
        }
        // Told later, as this can arrive during a view update.
        if !map.isMoved { Task { map.isMoved = true } }
    }

    func mapViewRegionIsChanging(_ view: MLNMapView) { tellScale() }

    func mapViewDidFinishRenderingFrame(_ view: MLNMapView, fullyRendered: Bool) {
        if view.zoomLevel < TrailTiles.near { trails.isExact = false } else if fullyRendered { trails.isExact = true }
    }

    func mapView(_ view: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        if view.userTrackingMode != .none { view.preferredFramesPerSecond = .init(rawValue: 60) }
        rest()
    }

    private func tellScale() {
        guard let pose else { return }
        photos.see(metres: pose.metres)
        trailPhotos.see(metres: pose.metres)
        if map.direction != pose.direction { map.direction = pose.direction }
        if map.isFar != (pose.metres > Self.far) { map.isFar.toggle() }
        if abs(map.metres - pose.metres) > map.metres * 0.001 { map.metres = pose.metres }
    }

    /// Also when more or less of the map can be seen, or the hiker is somewhere else.
    func rest() {
        Task { [weak self] in
            guard let self, let pose else { return }
            tellScale()
            keepQuiet()
            let view = pose.moved(by: shift)
            let sight = MapSight(view: view, size: seen.size)
            let isMiddle = map.place.map { view.offset(to: $0) }.map { hypot($0.x, $0.y) < 12 } ?? false
            if isMiddle != map.isPlaceInTheMiddle { map.isPlaceInTheMiddle = isMiddle }
            if map.now.map({ !$0.isAsGoodAs(sight) }) ?? true { map.now = sight }
            // While a route is changed there is still a place to go back to.
            guard map.camera == .free || map.camera == .here && kept == nil, !isReturning,
                map.sight.map({ !$0.isAsGoodAs(sight) }) ?? true
            else { return }
            map.sight = sight
        }
    }

    /// It rides on the sheet, and goes up when a row comes between. The names wait until it stands still.
    func smallPrintMoved() {
        makingRoom?.cancel()
        makingRoom = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.25))
            if !Task.isCancelled { self?.keepQuiet() }
        }
    }

    /// No name lies where the scale and the credit stand now.
    private func keepQuiet() {
        guard let view else { return }
        let spots = map.smallPrint.mapValues { frame in
            let frame = view.convert(frame, from: nil)
            let place = view.convert(CGPoint(x: frame.midX, y: frame.midY), toCoordinateFrom: view)
            return QuietPart.Spot(
                place: Coordinate(latitude: place.latitude, longitude: place.longitude), size: frame.size)
        }
        // With a hiker the map moves all the time, and a few points are nothing to work the names out again for.
        if map.camera.isFollowing, spots.count == quiet.spots.count,
            spots.allSatisfy({ print, spot in
                guard let old = quiet.spots[print], old.image == spot.image else { return false }
                let was = view.convert(old.place.location, toPointTo: view)
                let now = view.convert(spot.place.location, toPointTo: view)
                return hypot(now.x - was.x, now.y - was.y) < 12
            })
        {
            return
        }
        quiet.move(to: spots)
    }

    @objc private func tap(_ tap: UITapGestureRecognizer) {
        // With VoiceOver a double tap on the map would land on whatever is in its middle.
        guard let view, !UIAccessibility.isVoiceOverRunning else { return }
        // Beside the keyboard a tap only takes that away.
        if sheet.isTyping {
            view.window?.endEditing(true)
            return
        }
        // Beside the choice it only takes that away.
        if map.isChoosing {
            map.isChoosing = false
            return
        }
        let finger = tap.location(in: view)
        let place = view.convert(finger, toCoordinateFrom: view)
        let coordinate = Coordinate(latitude: place.latitude, longitude: place.longitude)
        // Nobody opens another trail in the middle of a hike.
        if map.scene.isOnTrail { return map.onBareMap(coordinate) }
        if let pose, let photo = photos.photo(at: coordinate, within: Finger.reach * pose.metres) {
            return map.tappedPhoto = photo
        }
        if let photo = trailPhotos.photo(under: finger, in: view) { return map.tappedTrailPhoto = photo }
        if let pose, map.onPlace(coordinate, Finger.reach * pose.metres) { return }
        let trails = trails(under: finger, in: view)
        guard let nearest = trails.first else { return map.onPick?(coordinate) ?? map.onBareMap(coordinate) }
        guard isVeryFar, trails.count > 1 else { return map.onTrail(nearest) }
        goCloser(to: coordinate)
    }

    /// The trails that a finger can mean, the nearest first.
    private func trails(under finger: CGPoint, in view: MLNMapView) -> [Hike.ID] {
        func features(_ layers: Set<String>, in box: CGRect) -> [any MLNFeature] {
            view.visibleFeatures(in: box, styleLayerIdentifiers: layers)
        }
        func name(in box: CGRect) -> Hike.ID? {
            features(TrailsPart.names, in: box).lazy.compactMap { $0.attribute(forKey: "id") as? String }.first
        }
        let around = CGRect(origin: finger, size: .zero)
        if let name = name(in: around.insetBy(dx: -2, dy: -2)) { return [name] }
        // The box has corners, where a line is farther away than a finger reaches.
        let lines = features(TrailsPart.lines, in: around.insetBy(dx: -Finger.reach, dy: -Finger.reach))
            .compactMap { line in
                Finger.away(Self.points(of: line, in: view), from: finger).map {
                    (trails: TrailLine.trails(line), away: $0)
                }
            }.sorted { $0.away < $1.away }
        // Where several share a path, the shortest is the one that is about here. The others only come by.
        func isShorter(_ a: Hike.ID, _ b: Hike.ID) -> Bool {
            (edition.outline(a)?.trailMiles ?? .infinity, a) < (edition.outline(b)?.trailMiles ?? .infinity, b)
        }
        let only = map.scene.trails?.only
        var found: [Hike.ID] = []
        for line in lines {
            found += line.trails.filter { !found.contains($0) && only?.contains($0) ?? true }.sorted(by: isShorter)
        }
        return found.isEmpty ? Finger.boxes(around: finger).lazy.compactMap(name).first.map { [$0] } ?? [] : found
    }

    /// Where a line of the map is on the screen.
    private static func points(of line: any MLNFeature, in view: MLNMapView) -> [[CGPoint]] {
        let lines = (line as? MLNMultiPolyline)?.polylines ?? [line as? MLNPolyline].compactMap(\.self)
        return lines.map { line in
            UnsafeBufferPointer(start: line.coordinates, count: Int(line.pointCount)).map {
                view.convert($0, toPointTo: view)
            }
        }
    }

    /// A finger covers many trails.
    var isVeryFar: Bool { (view?.zoomLevel ?? 0) < Self.near }

    /// A part of the way, to tell them apart.
    func goCloser(to place: Coordinate) {
        isUntouched = false
        guard let view else { return }
        let new = MapPose(middle: place, zoom: min(view.zoomLevel + 2.5, Self.near + 1.2), direction: 0)
        move(to: new.moved(by: CGPoint(x: -shift.x, y: -shift.y)))
    }
}

extension MLNCoordinateBounds {
    /// The hiker and the nearest hikes, or all of them when none is near.
    static func near(_ place: Coordinate?, of hikes: [Hike]) -> MLNCoordinateBounds? {
        let marks = hikes.compactMap { $0.mark ?? $0.start }
        guard let place else { return MLNCoordinateBounds(around: marks) }
        let nearest = marks.map { ($0, place.distance(to: $0)) }.sorted { $0.1 < $1.1 }.prefix(12)
        // Farther away than 100 km the map doesn't start at the hiker.
        guard let closest = nearest.first, closest.1 < 100_000 else { return MLNCoordinateBounds(around: marks) }
        return MLNCoordinateBounds(around: [place] + nearest.map(\.0))
    }
}
