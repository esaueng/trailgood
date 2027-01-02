import SwiftUI
import TrailKit

/// All of Michigan on the wrist: a finger moves the map, the crown and a double tap bring it closer, and a tap on a trail says
/// what it is. Before a hike, and during one with the hike over it.
struct FullMap: View {
    /// What is drawn over the map of a hike, and what is said of it.
    struct Hiking {
        var map: HikeMap
        /// The edition the hike began on, which can be that of the iPhone. Nil when nobody knows.
        var edition: Int?
        var start: Coordinate?
        /// In the color of what is wrong, if anything.
        var edge: Color?
    }

    let edition: Edition
    var hiking: Hiking?
    /// Opens the page of a trail. Nil during a hike, when no other can be started.
    var open: ((Hike.ID) -> Void)?
    let close: () -> Void

    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen
    @Environment(\.displayScale) private var scale
    @State private var engine: MapEngine?

    var body: some View {
        ZStack {
            Color(hex: Shade.land.dark)
            if let engine {
                MapScreen(engine: engine, hiking: hiking, open: open, close: close)
            }
        }
        .frame(width: screen.width, height: screen.height)
        .task(id: edition.number) {
            if engine?.edition.number == edition.number { return }
            let studio = model.mapTrails.studio(for: edition, scale: scale)
            // The iPhone can send a newer one at any time. The map stays where it is.
            if let engine { engine.use(studio) } else { engine = made(studio) }
        }
        .onChange(of: model.mapTrails.changes) { engine?.renewLand() }
        .onDisappear {
            engine?.isSeen = false
            model.mapTrails.forget()
        }
    }

    private func made(_ studio: MapStudio) -> MapEngine {
        let place = hiking?.map.me?.place ?? hiking?.start ?? model.whereabouts.place
        let camera = place.map {
            MapCamera(middle: WorldPoint($0), zoom: hiking == nil ? MapScreen.around : MapScreen.onTheTrail)
        }
        let new = MapEngine(
            studio, camera: camera ?? .wholeState(screen.size), size: screen.size, scale: scale)
        new.hiker(at: place.map { WorldPoint($0) })
        // Also before the watch knows where that is: it goes there once it does, unless the hiker moves the map first.
        if hiking == nil || hiking?.map.me != nil { new.follow(zoom: new.camera.zoom) }
        return new
    }
}

struct MapScreen: View {
    /// How close it is around the hiker at first: 3 miles from side to side.
    static let around = 12.5
    /// During a hike a mile.
    static let onTheTrail = 13.75
    /// From farther out no trail can be told from the next, so a tap comes closer.
    private static let tellsTrails = 9.5
    /// How far from a finger a trail can be, points.
    private static let reach = 22.0

    @Bindable var engine: MapEngine
    let hiking: FullMap.Hiking?
    let open: ((Hike.ID) -> Void)?
    let close: () -> Void

    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @FocusState private var isFocused: Bool
    @State private var picked: PickedTrail?
    @State private var cardHeight = 0.0
    /// What is closed around the hike once that is read.
    @State private var exact: ClosuresAround?

    /// - Parameter picked: A trail that was tapped already. Only tests have one.
    init(
        engine: MapEngine, hiking: FullMap.Hiking?, open: ((Hike.ID) -> Void)?, close: @escaping () -> Void,
        picked: PickedTrail? = nil
    ) {
        (self.engine, self.hiking, self.open, self.close) = (engine, hiking, open, close)
        _picked = State(initialValue: picked)
    }

    /// The trails and closures on the map. Nothing over it is from another edition.
    private var edition: Edition { engine.edition }

    private struct Reading: Equatable {
        var trail: Hike.ID?
        var edition: Int
    }

    /// Without a trail to follow nothing covers the map.
    private var question: ClosuresAround.Question? {
        guard let hiking, let hike = hiking.map.ground.hike, !hike.hasNoTrail else { return nil }
        return edition.closures(around: hike, from: hiking.edition, reach: MapSketch.reach)
    }

    private var closures: ClosuresAround? {
        guard let question else { return nil }
        return exact?.question == question ? exact : model.mapTrails.closures(question, in: edition)
    }

    private var me: DrawnMap.Me? {
        hiking == nil ? model.whereabouts.place.map { DrawnMap.Me(place: $0) } : hiking?.map.me
    }

    /// Nothing in here looks at `engine.camera`, or all of it would be worked out again for every frame that the map moves. What has
    /// to move is in views of its own, and only moves there.
    var body: some View {
        #if DEBUG
            let _ = MapTally.count(.screen)
        #endif
        let size = screen.size
        ZStack {
            MapFrames(engine: engine)
            MapPicturesView(engine: engine, size: size, scale: displayScale)
            // Under the hike, whose closed parts nothing may cover.
            MapLayerView(engine: engine, layer: engine.picked, size: size, scale: displayScale)
            MapLayerView(engine: engine, layer: engine.hike, size: size, scale: displayScale)
            if let me { HikerOnMap(engine: engine, me: me, size: size) }
            MapNamesView(engine: engine, size: size)
            touch
            TrailsInSight(engine: engine, size: size) { pick([$0]) }
            if !isDimmed { furniture }
            if isDimmed { Color.black.opacity(0.5).allowsHitTesting(false) }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .focusable().focused($isFocused)
        .modifier(MapCrown(engine: engine))
        .onAppear {
            isFocused = true
            engine.tellsPlaces = closeEnough - 3
            engine.isSeen = phase == .active && !isDimmed
        }
        .onChange(of: screen.size, initial: true) { engine.resize(screen.size) }
        .onChange(of: isCalm, initial: true) { engine.isCalm = isCalm }
        .onChange(of: phase) { engine.isSeen = phase == .active && !isDimmed }
        .onChange(of: isDimmed) { engine.isSeen = phase == .active && !isDimmed }
        .onChange(of: pickedSketch, initial: true) { engine.picked.show(pickedSketch) }
        .onChange(of: hikeSketch, initial: true) { engine.hike.show(hikeSketch) }
        .onChange(of: me?.place, initial: true) { old, new in
            engine.hiker(at: new.map { WorldPoint($0) })
            // The first time the watch knows where they are.
            if old == nil, new != nil, engine.isFollowing { follow() }
        }
        .onChange(of: taken, initial: true) { engine.clear = taken }
        // The card stays with its trail, whatever is new of it.
        .onChange(of: edition.number) { picked = picked?.followed(to: edition) }
        .task(id: Reading(trail: picked?.trail, edition: edition.number)) { await readPicked() }
        .task(id: question) {
            if let question { exact = await model.mapTrails.exactClosures(question, in: edition) }
        }
        .onChange(of: picked?.trail) {
            // The card has its name already.
            engine.unnamed = picked.map { [$0.trail] } ?? []
            if picked == nil { engine.keep(lift: 0) }
        }
    }

    private func readPicked() async {
        guard let trail = picked?.trail, let lines = await PickedTrail.lines(of: trail, in: edition),
            !Task.isCancelled
        else { return }
        picked?.take(lines)
    }

    private var closeEnough: Double { hiking == nil ? Self.around : Self.onTheTrail }

    // MARK: What is on the map

    private var pickedSketch: MapSketch? {
        picked?.lines(over: edition).map {
            MapSketch(edition: $0.edition, ground: $0.ground, isPicked: true, closedByOthers: $0.closedByOthers)
        }
    }

    private var hikeSketch: MapSketch? { hiking.map { Self.sketch($0, closures, edition: edition.number) } }

    /// The way ahead is there from the first picture, as it is what the hiker opens the map for, with what the map has in red
    /// over it.
    static func sketch(_ hiking: FullMap.Hiking, _ closures: ClosuresAround?, edition: Int) -> MapSketch {
        let map = hiking.map
        var sketch = MapSketch(edition: edition, ground: map.ground, knowsMore: hiking.edition != edition)
        (sketch.walked, sketch.back, sketch.ahead) = (map.walked, map.back, map.ahead)
        (sketch.closures, sketch.start) = (closures, hiking.start)
        if let me = map.me, let toTrail = map.toTrail { sketch.toTrail = [toTrail, me.place] }
        return sketch
    }

    // MARK: Gestures

    private var touch: some View {
        Color.clear.contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { engine.drag(by: $0.translation) }
                    .onEnded { engine.endDrag(speed: $0.velocity) }
            )
            .gesture(
                SpatialTapGesture(count: 2).onEnded { engine.comeCloser(around: $0.location) }
                    .exclusively(before: SpatialTapGesture().onEnded { tap(at: $0.location) })
            )
            .accessibilityElement()
            .accessibilityLabel(hiking.map(label) ?? MapWords.title)
            .modifier(SpokenSight(engine: engine, width: screen.width, knowsPlace: me != nil))
            .accessibilityIdentifier("map")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: engine.turn(to: engine.zoom + 1)
                case .decrement: engine.turn(to: engine.zoom - 1)
                @unknown default: break
                }
            }
            .accessibilityAction(.escape, close)
    }

    private func tap(at point: CGPoint) {
        guard engine.camera.zoom >= Self.tellsTrails else {
            // To the next zoom where they can be told.
            return engine.comeCloser(around: point, by: max(Self.tellsTrails + 0.5 - engine.camera.zoom, 1))
        }
        Task {
            let found = await engine.trails(at: point, within: Self.reach)
            pick(found.sorted { $0.trailMiles < $1.trailMiles }, at: point)
        }
    }

    private func pick(_ trails: [Hike], at point: CGPoint? = nil) {
        let isCardThere = picked != nil
        picked = PickedTrail(
            trails, of: edition, tapped: point.map { engine.camera.place(at: $0, in: screen.size) })
        // Otherwise once it is known how high the card is.
        if isCardThere { makeRoom() }
    }

    /// What was tapped goes halfway between the clock and the card, unless it is in sight above the card anyway.
    private func makeRoom() {
        guard let tapped = picked?.tapped else { return }
        let point = engine.camera.point(tapped, in: screen.size)
        guard point.y > size(ofCard: true).minY - 16 || room(for: toMeButton).contains(point) else { return }
        // Next to the button that lies there too.
        let left = min(point.x, room(for: toMeButton).minX - 8)
        engine.move(by: CGSize(width: point.x - left, height: point.y - middleAboveCard))
    }

    private var middleAboveCard: Double { (screen.clock.maxY + size(ofCard: true).minY) / 2 }

    // MARK: Around the map

    /// From the edge to the card, which doesn't touch the ring of a warning.
    private var margin: Double { hiking?.edge == nil ? screen.between(5, 7) : 2 * screen.inset + 2 }
    /// Of a button that can be seen. More of it can be touched.
    private var across: Double { screen.between(30, 32) }

    /// Where the card is, or would be.
    private func size(ofCard isShown: Bool) -> CGRect {
        let height = isShown ? max(cardHeight, screen.between(66, 72)) : 0
        return CGRect(
            x: margin, y: screen.height - margin - height, width: screen.width - 2 * margin, height: height)
    }

    /// What a button takes of the map.
    private func room(for middle: CGPoint) -> CGRect {
        let wide = across + 8
        return CGRect(x: middle.x - wide / 2, y: middle.y - wide / 2, width: wide, height: wide)
    }

    /// What names have to stay clear of.
    private var taken: [CGRect] {
        var taken = [
            // And the sign before it, such as the red one when the iPhone is away.
            CGRect(
                x: screen.clock.minX - 24, y: 0, width: screen.width - screen.clock.minX + 24,
                height: screen.clock.maxY + 4),
            room(for: closeButton), room(for: toMeButton),
        ]
        taken += roundCorners
        if picked != nil {
            taken.append(size(ofCard: true).insetBy(dx: 0, dy: -3))
        } else {
            taken.append(CGRect(x: 0, y: screen.height - 48, width: screen.between(88, 98), height: 48))
        }
        return taken
    }

    /// What the round corners of the screen cut off, in a few steps.
    private var roundCorners: [CGRect] {
        let radius = screen.corner
        let steps = [0, 0.08, 0.2, 0.4, 1]
        return zip(steps, steps.dropFirst()).flatMap { from, to in
            let wide = radius * (1 - (1 - (1 - from) * (1 - from)).squareRoot())
            let (top, high) = (from * radius, (to - from) * radius)
            return [0, screen.width - wide].flatMap { x in
                [top, screen.height - top - high].map { CGRect(x: x, y: $0, width: wide, height: high) }
            }
        }
    }

    private var closeButton: CGPoint {
        CGPoint(x: screen.side(ringed: false) + 14, y: max(screen.clock.midY, across / 2 + 4))
    }
    /// At the bottom right, or above the card.
    private var toMeButton: CGPoint {
        CGPoint(
            x: screen.width - screen.between(24, 28),
            y: picked == nil ? screen.height - screen.between(24, 28) : size(ofCard: true).minY - 5 - across / 2)
    }

    @ViewBuilder private var furniture: some View {
        LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.2))
            .allowsHitTesting(false)
        if let edge = hiking?.edge { RingView(shown: .warning(edge)).equatable() }
        MapButton(sign: "xmark", name: MapWords.close, across: across, action: close).position(closeButton)
        // Always there, so that a tap brings the hiker back from anywhere.
        MapButton(
            sign: isWithMe ? "location.fill" : "location", name: me == nil ? MapWords.findMe : MapWords.toMe,
            across: across
        ) { goToMe() }
        .accessibilityValue(isWithMe ? MapWords.isWithMe : "")
        .disabled(model.whereabouts.isLooking && me == nil)
        .position(toMeButton)
        if let picked, let hike = edition.outline(picked.trail) {
            MapCard(
                hike: hike, away: (me?.place).map(hike.distance), index: picked.index, count: picked.trails.count,
                corner: screen.corner - margin, open: open.map { open in { open(hike.id) } },
                next: { self.picked?.showNext(of: edition) }
            ) { self.picked = nil }
            .equatable()
            .onGeometryChange(for: Double.self) {
                $0.size.height
            } action: {
                cardHeight = $0
                // It grows by a line once it is known how far away the trail is.
                if self.picked?.tapped == nil { engine.keep(lift: lift) } else { makeRoom() }
            }
            .padding(margin)
            .frame(maxHeight: .infinity, alignment: .bottom)
        } else {
            MapScale(engine: engine)
                .padding(.leading, screen.between(24, 30)).padding(.bottom, screen.between(14, 18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            if hiking == nil, me == nil, let issue = model.whereabouts.issue {
                Text(MapWords.location(issue)).font(.words).foregroundStyle(.care).multilineTextAlignment(.center)
                    .padding(8).background(.careGround, in: .rect(cornerRadius: 12))
                    .padding(.horizontal, 14).allowsHitTesting(false)
            }
        }
    }

    /// Not from so far out that nobody could tell where they are, and not under a card.
    private var isWithMe: Bool {
        engine.isFollowing && me != nil && !engine.isFarOut && !isUnderTheCard(lift: engine.lift, by: 6)
    }

    /// Whether the card hides the hiker, or `room` points around them, when they are so far above the middle of the screen.
    private func isUnderTheCard(lift: Double, by room: Double) -> Bool {
        picked != nil && size(ofCard: true).minY - room < screen.height / 2 - lift
    }

    /// Into the middle of what a card leaves of the map, when it would lie over the hiker otherwise.
    private var lift: Double {
        isUnderTheCard(lift: 0, by: 16) ? screen.height / 2 - middleAboveCard : 0
    }

    private func follow() { engine.follow(zoom: closeEnough, lift: lift) }

    private func goToMe() {
        // What was tapped has had its turn.
        picked?.tapped = nil
        follow()
        guard hiking == nil else { return }
        Task {
            // The question only comes now, after a tap that asks for it. Without a hike the place can be a minute old.
            await model.whereabouts.look(asking: true)
            guard me == nil, let issue = model.whereabouts.issue else { return }
            // Why nobody is on the map is said in the middle of it, where a card can be.
            picked = nil
            AccessibilityNotification.Announcement(MapWords.location(issue)).post()
        }
    }

    // MARK: VoiceOver

    private func label(_ hiking: FullMap.Hiking) -> String {
        guard let hike = hiking.map.ground.hike else { return MapWords.title }
        let known = edition.isOlder(than: hiking.edition) ? nil : edition.outline(hike.id)
        return MapWords.hike(hike, known: known, isSomethingClosed: closures?.isSomethingClose == true)
    }
}

/// The crown brings the map closer. Where that stands changes with the map, so it is looked at in here alone.
private struct MapCrown: ViewModifier {
    let engine: MapEngine

    func body(content: Content) -> some View {
        content
            .digitalCrownRotation(
                Binding {
                    engine.zoom
                } set: {
                    engine.turn(to: $0)
                }, from: engine.zooms.lowerBound, through: engine.zooms.upperBound, by: 0.05, sensitivity: .medium,
                isContinuous: false, isHapticFeedbackEnabled: false
            )
            .digitalCrownAccessory(.hidden)
    }
}

/// Asks for the next frame as long as the map moves by itself.
private struct MapFrames: View {
    let engine: MapEngine

    var body: some View {
        if engine.isGliding {
            TimelineView(.animation) { time in
                Color.clear.onChange(of: time.date) { engine.step() }
            }
        }
    }
}

/// How far it is on the map. Along the way north a point is a little less, but nobody sees that before the map rests.
private struct MapScale: View {
    let engine: MapEngine

    var body: some View {
        ScaleBar(scale: 1 / MapCamera.metres(ofPointAt: engine.rested.middle, zoom: engine.camera.zoom))
    }
}

/// What VoiceOver says of what is on the screen, once the map rests.
private struct SpokenSight: ViewModifier {
    let engine: MapEngine
    let width: Double
    let knowsPlace: Bool

    func body(content: Content) -> some View { content.accessibilityValue(words) }

    private var words: String {
        let camera = engine.rested
        func far(_ name: MapName) -> Double {
            hypot(name.place.x - camera.middle.x, name.place.y - camera.middle.y)
        }
        return MapWords.sight(
            isAroundYou: engine.isFollowing && knowsPlace,
            town: engine.names.filter(\.isTown).min { far($0) < far($1) }?.text, across: camera.metres * width,
            isAll: camera.zoom <= engine.zooms.lowerBound + 0.01)
    }
}

/// Something to find for whoever can't see the lines. It is where they are once the map rests.
private struct TrailsInSight: View {
    let engine: MapEngine
    let size: CGSize
    let pick: (Hike) -> Void

    var body: some View {
        ForEach(engine.inSight.prefix(8), id: \.trail.id) { hike, place in
            let point = engine.rested.point(place, in: size)
            Color.clear.frame(width: 30, height: 30)
                .accessibilityElement()
                .accessibilityLabel([hike.name, NoticeText(hike).brief].compactMap(\.self).joined(separator: ", "))
                .accessibilityIdentifier("trail-\(hike.id)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { pick(hike) }
                .position(x: min(max(point.x, 15), size.width - 15), y: min(max(point.y, 15), size.height - 15))
                .allowsHitTesting(false)
        }
    }
}

/// The pictures of the map. Where they are only changes with the map, so moving it draws nothing.
struct MapPicturesView: View {
    let engine: MapEngine
    let size: CGSize
    let scale: Double

    var body: some View {
        let camera = engine.camera
        ZStack(alignment: .topLeading) {
            ForEach(engine.pictures, id: \.id) { picture in
                let frame = frame(picture.id, in: camera)
                Image(decorative: picture.image, scale: scale).resizable().interpolation(.low)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// From its pixels in the world it was drawn for to the points of the screen now.
    private func frame(_ id: MapPictureID, in camera: MapCamera) -> CGRect {
        let pixels = id.pixels(scale)
        let world = MapCamera.world(at: id.zoom) * scale
        let grown = camera.world / world
        return CGRect(
            x: pixels.minX * grown - camera.middle.x * camera.world + size.width / 2,
            y: pixels.minY * grown - camera.middle.y * camera.world + size.height / 2, width: pixels.width * grown,
            height: pixels.height * grown)
    }
}

/// The names, which move with the map and stay as large as they are. Moving them draws nothing.
private struct MapNamesView: View {
    let engine: MapEngine
    let size: CGSize
    @Environment(\.displayScale) private var scale

    var body: some View {
        let camera = engine.camera
        ZStack(alignment: .topLeading) {
            ForEach(engine.names) { name in
                let frame = name.frame(in: camera, size)
                // On whole pixels, or the letters would be soft.
                Image(decorative: name.picture, scale: scale).resizable()
                    .frame(width: frame.width, height: frame.height)
                    .offset(
                        x: (frame.minX * scale).rounded() / scale, y: (frame.minY * scale).rounded() / scale)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
