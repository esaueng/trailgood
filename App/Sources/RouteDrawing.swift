import Observation
import SwiftUI
import TrailKit

/// A route while it is drawn, on the map or from the list. The trails around are read ahead, while the hiker still looks
/// at the map, so that every tap is answered at once.
@MainActor @Observable
final class RouteDrawing {
    /// What it is so far, worked out once for each tap.
    struct SoFar: Equatable {
        var line: [Coordinate]
        var length: Double
        var shape: Route.Shape
        /// Nil when it isn't known for all of it.
        var climb: Climb?
    }

    /// A tap that came before the trails there were read.
    private struct Tap {
        var place: Coordinate
        var reach: Double
    }

    /// The route to change. Nil for a new one.
    let plan: RoutePlan?
    /// `plan` is saved already, so the changed one takes its place.
    let isSaved: Bool

    private(set) var builder: RouteBuilder?
    /// Nil until there is something to save.
    private(set) var soFar: SoFar?
    private(set) var isReading = false
    private(set) var isUnreadable = false
    private(set) var refusal: RefusalText?
    /// The trail to start on, as chosen in the list.
    private(set) var listed: Hike?
    /// How often something was added or taken back.
    private(set) var changes = 0
    private(set) var isSaving = false
    var asksToLeave = false

    private var waiting: Tap?
    /// How often the trails were read: only the last reading counts.
    @ObservationIgnored private var readings = 0
    /// The reading that `builder` is from.
    private var reading = 0
    /// The middle of the trails that are there, when they are those around a place.
    @ObservationIgnored private var middle: Coordinate?
    /// The route as it was before any change, and how many places it goes over.
    @ObservationIgnored private var first: (line: [Coordinate], stops: Int) = ([], 0)
    @ObservationIgnored private var leave: () -> Void = {}
    @ObservationIgnored private unowned let model: AppModel

    /// The trails that are read reach 20 miles, so this far from their middle, m, they are all there for a day's walk.
    private static let near = 8_000.0
    /// The reach of those trails, m.
    private static let farthest = 32_000.0
    /// From farther out than this, m for each point, nobody taps a trail next.
    private static let closeEnough = 60.0

    init(_ model: AppModel, changing plan: RoutePlan? = nil, isSaved: Bool = false) {
        (self.model, self.plan, self.isSaved, listed) = (model, plan, isSaved, plan?.along.first)
        if let hike = plan?.hike { read { await model.builder(around: hike, changing: plan?.route) } }
    }

    // MARK: What it is so far

    var isEmpty: Bool { builder?.isEmpty ?? true }

    /// Something is there that would be gone.
    var hasSomethingToLose: Bool { soFar.map { $0.line != first.line } ?? false }

    /// A route that can be walked and is as it was needn't be saved again.
    var canSave: Bool {
        guard let soFar, !isSaving else { return false }
        return !(isSaved && plan?.isReady == true && soFar.line == first.line)
    }

    /// For the map.
    var scene: MapScene.Drawing {
        let stops = builder?.stops ?? []
        // Of a route to change only its ends, and then every place that was tapped.
        let old = max(first.stops - 1, 1)
        return MapScene.Drawing(
            network: builder?.network, reading: builder == nil ? 0 : reading, line: soFar?.line ?? [],
            stops: Array(stops.prefix(1) + stops.dropFirst(old)), waiting: waiting?.place)
    }

    /// The map hasn't been touched yet, so it still shows all of the route to change.
    var isAsItWas: Bool { changes == 0 }

    // MARK: Reading the trails

    /// The hiker looks at this part of the map now.
    func look(at place: Coordinate, metres: Double) {
        // On its way to a trail from the list the map still shows another place.
        guard plan == nil, listed == nil, isEmpty, metres <= Self.closeEnough, !isNear(place) else { return }
        readAround(place)
    }

    /// The trails around there are read, or on their way.
    private func isNear(_ place: Coordinate) -> Bool {
        if let middle { return middle.distance(to: place) <= Self.near }
        return listed.map { $0.distance(from: place) <= Self.near } ?? false
    }

    private func readAround(_ place: Coordinate) {
        (middle, listed) = (place, nil)
        read { [model] in await model.builder(around: place) }
    }

    private func read(_ make: @escaping () async -> RouteBuilder?) {
        readings += 1
        let reading = readings
        (isReading, isUnreadable) = (true, false)
        Task {
            let new = await make()
            guard reading == readings else { return }
            (builder, isReading, isUnreadable) = (new, false, new == nil)
            self.reading = reading
            settle()
            first = (soFar?.line ?? [], new?.stops.count ?? 0)
            if let tap = waiting {
                waiting = nil
                add(tap)
            }
        }
    }

    /// From the list.
    func choose(_ hike: Hike) {
        (builder, soFar, refusal, waiting, middle, listed) = (nil, nil, nil, nil, nil, hike)
        read { [model] in await model.builder(around: hike, changing: nil) }
        show(hike.lines.joined())
    }

    /// Nothing is drawn yet, and the hiker wants to do it somewhere else.
    func chooseAnother() {
        // What is read now isn't wanted any more.
        readings += 1
        (builder, refusal, middle, listed, isReading, isUnreadable) = (nil, nil, nil, nil, false, false)
    }

    // MARK: Changing it

    /// A finger on the map.
    ///
    /// - Parameter reach: How far from there the trail can be, m.
    func tap(_ place: Coordinate, reach: Double, on map: MapModel, of edition: Edition) {
        if map.isFar {
            let isTrail = map.goCloser(to: place, reach: reach, of: edition)
            refusal = isTrail ? nil : RefusalText(.notATrail)
            return
        }
        let tap = Tap(place: place, reach: reach)
        if builder != nil, !isEmpty || isNear(place) { return add(tap) }
        waiting = tap
        if plan == nil, !isReading || !isNear(place) { readAround(place) }
    }

    private func add(_ tap: Tap) {
        change { builder in
            if let start = builder.start, start.distance(to: tap.place) > Self.farthest {
                return RefusalText(
                    title: "Too far for one route", text: "Tap a trail closer to where you started.")
            }
            return builder.add(tap.place, within: tap.reach).map { RefusalText($0) }
        }
    }

    /// What was wrong with a tap says nothing about the list, and the other way round.
    func forgetRefusal() { refusal = nil }

    func undo() { step { $0.undo() } }
    func closeLoop() { step { $0.closeLoop() } }
    func goBack() { step { $0.goBack() } }
    func startOver() { step { $0.startOver() } }

    func begin(at start: RouteBuilder.Start) {
        step { $0.begin(at: start) }
        show([start.coordinate])
    }

    func take(_ choice: RouteBuilder.Choice) {
        change {
            $0.take(choice)
            return choice.refusal.map { RefusalText($0) }
        }
        if let line = soFar?.line { show(line) }
    }

    /// The map follows the list. A finger on the map moves it itself.
    private func show(_ places: some Sequence<Coordinate>) {
        if let area = MapArea(around: places) { model.frame.map.go(to: area) }
    }

    private func step(_ act: (inout RouteBuilder) -> Void) {
        change {
            act(&$0)
            return nil
        }
    }

    private func change(_ act: (inout RouteBuilder) -> RefusalText?) {
        guard var now = builder, !isSaving else { return }
        refusal = act(&now)
        guard refusal == nil else { return UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        builder = now
        changes += 1
        settle()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func settle() {
        guard let builder, builder.isRoute else { return soFar = nil }
        let line = builder.line
        let climb = builder.network.elevation(along: line).map { Climb(up: $0.climb, down: $0.descent) }
        let route = Route(name: "", savedAt: 0, line: line)
        soFar = SoFar(line: line, length: route.length, shape: route.shape, climb: climb)
    }

    // MARK: Leaving

    /// Asks first when something would be lost.
    func leave(_ then: @escaping () -> Void) {
        guard hasSomethingToLose else { return then() }
        (leave, asksToLeave) = (then, true)
    }

    func leaveNow() {
        asksToLeave = false
        leave()
    }

    func save() {
        guard canSave, let line = soFar?.line, let builder else { return }
        isSaving = true
        let old = isSaved ? plan?.route : nil
        let hike = builder.hikes.first
        // A name the hiker gave it stays, and one it got by itself goes with the route.
        let kept = plan.flatMap { $0.route.hasSuggestedName(on: $0.along.first?.name) ? nil : $0.route.name }
        let route = Route(
            id: old?.id ?? UUID(), name: kept ?? model.suggestedName(for: line, on: hike, besides: old?.id),
            savedAt: old?.savedAt ?? Date.now.timeIntervalSince1970, line: line)
        Task {
            if await model.save(route) { model.show(route.id) }
            isSaving = false
        }
    }
}

extension RouteDrawing: Hashable {
    nonisolated static func == (a: RouteDrawing, b: RouteDrawing) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
