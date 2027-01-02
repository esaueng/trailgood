import SwiftUI
import TrailKit

/// The sheet during a hike: three numbers and two buttons, and pulled up how high it goes, how long it takes and what is
/// ahead. What is happening now is over the map, in `HikeBand`.
struct FollowView: View {
    @Bindable var session: HikeSession
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    /// This page, among those of the hike that are on the screen.
    @State private var viewer = UUID()
    @State private var asksIfTiny = false
    /// What iOS asks is only asked for once in a hike.
    @State private var asksToAllow = false
    @State private var hasAsked = false
    @State private var kept = Kept<Now>()
    @State private var keptMore = Kept<More>()
    /// Where another trail on the same path is closed.
    @State private var closedByOthers: [[Coordinate]] = []

    /// All that changes with every step.
    private struct Now {
        var figures: [HikeFigures.Figure]
        var problems: [String]
        /// About the watch, when the hike is on both.
        var other: String?
        var isOtherImportant: Bool
        var oldClosures: String?
        var scene: MapScene
        var camera: MapCamera

        @MainActor init(_ session: HikeSession, _ companion: HikeCompanion) {
            (other, isOtherImportant) = (companion.line, companion.isLineImportant)
            let (hike, tracker, guidance) = (session.hike, session.tracker, session.guidance)
            figures = session.figures().all
            problems = [session.saveProblem, session.closureProblem, session.routeProblem].compactMap(\.self)
            oldClosures = session.shown(withTrails: false).oldClosures()
            scene = MapScene(
                // A route is on trails that are all still there.
                trails: .init(without: hike.route == nil ? [hike.id] : []),
                walk: MapScene.Walk(
                    hike: session.shown(withTrails: false), walked: tracker.path,
                    back: guidance.showsWayBack ? guidance.wayBack?.line ?? [] : [], ahead: session.ahead),
                you: tracker.lastFix.map { MapScene.You(place: $0.coordinate, facing: session.facing) },
                isOnTrail: true,
                label:
                    hike.hasNoTrail
                    ? "Map of where you have walked and where you are"
                    : "\(hike.lines(.closed).isEmpty ? "" : "A part of the trail is closed. ")Map of the trail and where you are"
            )
            camera =
                tracker.lastFix != nil
                ? .following(turns: MapModel.turnsWithMe.value)
                : MapArea(around: hike.lines.joined()).map(MapCamera.around) ?? .free
        }
    }

    /// What is only in sight once the sheet is pulled up.
    private struct More {
        var elevation: (profile: ElevationProfile, here: Double, total: Double)?
        var climbLeft: Double?
        var times: HikeTimes
        var upcoming: [Upcoming]
        var forecastMade: Date?

        @MainActor init(_ session: HikeSession) {
            if case .onRoute(let place) = session.guidance.now, let (profile, here) = session.elevation {
                elevation = (profile, here, place.total)
            }
            climbLeft = session.climbLeft
            times = session.times()
            upcoming = session.upcoming()
            // Without rain in the list nobody may take it for a promise that it stays dry.
            if upcoming.contains(where: { $0.kind == .rain || $0.kind == .thunder }) {
                forecastMade = session.weather?.forecast?.made
            }
        }
    }

    var body: some View {
        let isSeen = phase != .background
        let sheet = model.frame.sheet
        let now = kept.value(isSeen: isSeen) { Now(session, model.companion) }
        let more = keptMore.value(isSeen: isSeen && (sheet.stop > .low || sheet.isDragged)) { More(session) }
        SheetPage {
            HikeNumbers(figures: now.figures).padding(.top, 4)
            ForEach(now.problems, id: \.self) { problem in
                Text(problem).fontWeight(.semibold).foregroundStyle(.care)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.careGround, in: .rect(cornerRadius: 16)).padding(.top, 10)
            }
            if let other = now.other { onWatch(other, isImportant: now.isOtherImportant) }
            if let text = now.oldClosures { oldClosures(text) }
            Color.clear.frame(height: 8)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if let (profile, here, total) = more.elevation {
                    HikeElevation(profile: profile, here: here, total: total, climbLeft: more.climbLeft)
                }
                time(more.times)
                if model.companion.hasHeart { HeartNow(heart: model.companion.heart) }
                if !more.upcoming.isEmpty { ahead(more) }
            }
            .padding(.top, 6)
            .opacity(model.frame.isPutAway ? 0 : 1)
        } buttons: {
            buttons
        }
        .onMap(scene(now), now.camera)
        // Again once the hike has learned of some of them, so that none is drawn twice.
        .task(id: [edition.number, session.closures?.edition ?? 0, session.closures?.isPart == true ? 1 : 0]) {
            // The others know the closures of all trails around them already.
            let hike = session.hike
            guard hike.route == nil, !hike.hasNoTrail else { return }
            await lookUp {
                await edition.closedByOthers(on: hike)
            } then: {
                closedByOthers = $0
            }
        }
        .onChange(of: phase, initial: true) {
            session.watch(phase == .active, by: viewer)
            if phase != .active { session.flush() }
        }
        .onDisappear { session.watch(false, by: viewer) }
        // That it isn't being saved has to be seen.
        .onChange(of: session.saveProblem) { if session.saveProblem != nil { model.frame.isPutAway = false } }
        .sheet(
            isPresented: Binding {
                session.farAway != nil
            } set: {
                if !$0 { session.farAway = nil }
            }
        ) { farSheet }
        .sheet(
            isPresented: Binding {
                model.companion.lateEnd != nil
            } set: {
                // Put away without an answer the hike goes on: nothing is lost by that.
                if !$0 { model.companion.answer(keeps: true) }
            }
        ) { lateSheet }
        .sheet(isPresented: $asksIfTiny) { tinySheet }
        .task(id: phase == .active && session.isFollowing) {
            guard phase == .active, session.isFollowing, !hasAsked, await PermissionSheet.hasToAsk() else { return }
            (hasAsked, asksToAllow) = (true, true)
        }
        .sheet(isPresented: $asksToAllow) { allowSheet }
    }

    private func scene(_ now: Now) -> MapScene {
        var scene = now.scene
        scene.walk?.closedByOthers = closedByOthers
        return scene
    }

    private func onWatch(_ text: String, isImportant: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: isImportant ? "applewatch.slash" : "applewatch").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).foregroundStyle(isImportant ? .ink : .soft)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("other-device")
        .padding(.top, 10)
    }

    /// Under the numbers, so that it takes nothing from what is happening now. It stays there, and says nothing by itself.
    private func oldClosures(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            MarkSign(mark: "!", color: .care)
            Text(text).font(.subheadline).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("old-closures")
        }
        .padding(.top, 10)
    }

    // MARK: Pulled up

    private func time(_ times: HikeTimes) -> some View {
        PageBlock(title: "Time") {
            Text([times.toGo, times.range].compactMap(\.self).joined(separator: ", "))
                .font(.subheadline).foregroundStyle(.soft)
        } content: {
            Pair {
                SmallFigure(value: times.walked, name: "walking so far")
                SmallFigure(
                    value: times.average ?? "–", name: "average, \(Units.paceName)",
                    spoken: "\(times.averageSpoken ?? "Not known"), average")
            }
        }
    }

    private func ahead(_ more: More) -> some View {
        PageBlock(title: "Ahead") {
            if let made = more.forecastMade {
                Text("Forecast from \(Units.hour(made, seenAt: .now))").font(.subheadline).foregroundStyle(.soft)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(more.upcoming) { next in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: next.symbol).foregroundStyle(.soft).frame(width: 26).accessibilityHidden(true)
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(next.title).font(.heading)
                                Spacer(minLength: 8)
                                Text(next.time).foregroundStyle(.soft)
                            }
                            VStack(alignment: .leading) {
                                Text(next.title).font(.heading)
                                Text(next.time).foregroundStyle(.soft)
                            }
                        }
                    }
                    .foregroundStyle(.ink)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Buttons

    /// While the watch hasn't answered yet, nothing can be said twice.
    private var buttons: some View { choices.disabled(model.companion.isWaiting) }

    @ViewBuilder private var choices: some View {
        if session.recording.isPaused {
            SideBySide {
                Button("Keep hiking") { session.goOn() }.buttonStyle(.main)
            } other: {
                endButton.buttonStyle(.outline)
            }
        } else if session.issue != nil {
            SideBySide {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .buttonStyle(.main)
            } other: {
                pauseButton
            }
        } else {
            switch session.guidance.now {
            case .back, .routeEnd:
                SideBySide {
                    endButton.buttonStyle(.main)
                } other: {
                    Button("Walk on") { session.walkOn() }.buttonStyle(.outline)
                }
            case .driving:
                endButton.buttonStyle(.main)
            default:
                if session.wantsWayBack, session.guidance.wayBack != nil {
                    SideBySide {
                        Button("Keep hiking") { session.lead(back: false) }.buttonStyle(.main)
                    } other: {
                        pauseButton
                    }
                } else if session.guidance.offersWayBack {
                    SideBySide {
                        Button("Way back") { session.lead(back: true) }.buttonStyle(.main)
                    } other: {
                        pauseButton
                    }
                } else {
                    pauseButton
                }
            }
        }
    }

    private var pauseButton: some View { Button("Pause") { session.pause() }.buttonStyle(.outline) }

    private var endButton: some View {
        Button("End hike") { if session.isTiny { asksIfTiny = true } else { model.end(session) } }
    }

    // MARK: Questions

    private var farSheet: some View {
        AskSheet(.startedTooFar(session.farAway)) {
            Button("Stop this hike") {
                session.farAway = nil
                model.discard(session)
            }
            .buttonStyle(.main)
            Button("Keep hiking") { session.farAway = nil }.buttonStyle(.quiet)
        }
    }

    private var lateSheet: some View {
        AskSheet(.endedThere(model.companion.lateEnd)) {
            Button("Keep hiking") { model.companion.answer(keeps: true) }.buttonStyle(.main)
            Button("End hike") { model.companion.answer(keeps: false) }.buttonStyle(.quiet)
        }
    }

    /// The hike began on the watch, and iOS hasn't asked anything yet.
    private var allowSheet: some View {
        AskSheet(
            title: "This hike is on your Apple Watch too",
            texts: [
                "To go on when your watch can’t, this iPhone needs your location. To warn you then, it has to be allowed to notify you."
            ]
        ) {
            Button("Allow") {
                asksToAllow = false
                Task { await model.allowToFollow() }
            }
            .buttonStyle(.main)
            Button("Not now") { asksToAllow = false }.buttonStyle(.quiet)
        }
    }

    private var tinySheet: some View {
        AskSheet(.hardlyLeft(session.tracker.distance)) {
            Button("Keep hiking") {
                asksIfTiny = false
                session.goOn()
            }
            .buttonStyle(.main)
            Button("Stop without saving") {
                asksIfTiny = false
                model.discard(session)
            }
            .buttonStyle(OutlineButton(color: .stop))
        }
    }
}

/// The three numbers. Each stays where it is while they change, and rolls to its new value.
private struct HikeNumbers: View {
    let figures: [HikeFigures.Figure]
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(Columns(shares: [0.29, 0.38, 0.33]))
        layout {
            // By their place, as what they are changes too.
            ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                VStack(alignment: .leading, spacing: 0) {
                    Text(figure.value).font(.figure).monospacedDigit().foregroundStyle(.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Text(figure.name).font(.subheadline).foregroundStyle(.soft).fixedSize(
                        horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(figure.spoken)
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: figures)
    }
}

/// Next to each other, each with its share of the width.
private struct Columns: Layout {
    let shares: [Double]
    private static let gap = 8.0

    private func width(_ index: Int, of whole: Double) -> Double {
        (whole - Self.gap * Double(shares.count - 1)) * (index < shares.count ? shares[index] : 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 340, height: 0)).width
        let heights = subviews.enumerated().map { index, view in
            view.sizeThatFits(ProposedViewSize(width: width(index, of: whole), height: nil)).height
        }
        return CGSize(width: whole, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            let width = width(index, of: bounds.width)
            view.place(
                at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Self.gap
        }
    }
}

/// Two numbers next to each other, or one under the other with large text.
private struct Pair<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout { content.frame(maxWidth: .infinity, alignment: .leading) }
    }
}

private struct SmallFigure: View {
    let value: String
    let name: String
    var spoken: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.smallFigure).monospacedDigit().foregroundStyle(.ink)
            Text(name).font(.subheadline).foregroundStyle(.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken ?? "\(Units.spoken(value)), \(name)")
        .accessibilityAddTraits(.isStaticText)
    }
}
