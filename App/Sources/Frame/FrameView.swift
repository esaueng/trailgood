import SwiftUI
import TrailKit

/// The map, the sheet over it and the bar over both. Everything the app shows but the screen of a hike is in here.
struct FrameView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    /// The tabs that were opened. They stay as the hiker left them.
    @State private var visited: Set<Frame.Tab> = [.find]
    @State private var showsCredit = false

    private var frame: Frame { model.frame }
    private var isPage: Bool { !frame.pages.isEmpty }

    var body: some View {
        GeometryReader { space in
            let screen = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
            let bar = max(Bar.edge, space.safeAreaInsets.bottom - 8)
            let tops = Tops(
                screen: screen, status: space.safeAreaInsets.top, home: space.safeAreaInsets.bottom,
                bar: isPage ? 0 : bar + Bar.height)
            ZStack(alignment: .bottom) {
                map(tops)
                UnderClock(height: space.safeAreaInsets.top - 12).frame(maxHeight: .infinity, alignment: .top)
                corner(tops)
                Under(frame: frame, tops: tops) { showsCredit = true }
                TheSheet(frame: frame, tops: tops) { screens }
                if frame.tab == .find, !isPage { Trailhead(edition: edition, bottom: tops.bar + 8) }
                Bottom(frame: frame, edge: bar, go: go)
            }
            .frame(height: screen)
            .ignoresSafeArea()
            .onChange(of: heights(tops), initial: true) { frame.sheet.use(heights(tops)) }
            .onChange(of: isPage) { frame.map.host?.rest() }
        }
        // The sheet has the search at its top, so nothing has to make room for the keyboard.
        .ignoresSafeArea(.keyboard)
        .onChange(of: reduceMotion, initial: true) { frame.sheet.isCalm = reduceMotion }
        .onChange(of: textSize, initial: true) { frame.sheet.opensTall = textSize.isAccessibilitySize }
        .onChange(of: frame.tab, initial: true) { visited.insert(frame.tab) }
        .onChange(of: model.whereabouts.place, initial: true) { frame.map.place = model.whereabouts.place }
        .onAppear {
            frame.map.onTrail = { id in
                if frame.pages.isEmpty { frame.open(.hike(id)) } else { frame.turn(to: .hike(id)) }
            }
            frame.map.onBareMap = { _ in
                withAnimation(SheetModel.motion(isCalm: reduceMotion)) { frame.isPutAway.toggle() }
            }
        }
        .sheet(isPresented: $showsCredit) { CreditSheet(edition: edition) { showsCredit = false } }
    }

    /// Heights of the screen and of what is always on it, points from the bottom.
    struct Tops: Equatable {
        var screen: Double
        var status: Double
        var home: Double
        /// The upper edge of the bar. 0 without one.
        var bar: Double
    }

    private func heights(_ tops: Tops) -> SheetModel.Heights {
        let tall = tops.screen - tops.status - 2
        let share = isPage ? 0.64 : frame.tab == .plan ? 0.6 : 0.56
        let half = min(tops.screen * share, tall)
        // Behind the bar only the bar is there.
        return SheetModel.Heights(low: isPage ? min(max(frame.lowPage, 120), half - 60) : 0, half: half, tall: tall)
    }

    private func go(_ tab: Frame.Tab) {
        guard !frame.sheet.wasJustDragged else { return }
        if tab == .find, frame.tab == .find {
            if frame.sheet.stop == .low {
                frame.sheet.settle(at: frame.sheet.opening)
                frame.wantsToType += 1
            } else {
                frame.sheet.settle(at: .low)
            }
        } else if tab == frame.tab {
            frame.sheet.settle(at: frame.sheet.stop == .low ? frame.sheet.opening : .low)
        } else {
            // The map is what Find opens with, and the others are about what is on the sheet.
            frame.go(to: tab, at: tab == .find ? .low : nil)
        }
    }

    // MARK: On the map

    private func map(_ tops: Tops) -> some View {
        let covered = tops.bar + (frame.hasTrailhead ? Trailhead.height + 8 : 0)
        return TheMap(
            map: frame.map, sheet: frame.sheet, edition: edition, ground: model.maps.ground(of: edition),
            covered: UIEdgeInsets(top: tops.status, left: 0, bottom: covered, right: 0), scene: frame.map.scene,
            place: frame.map.place
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(frame.map.scene.label)
        .accessibilityIdentifier("map")
        .accessibilitySortPriority(-1)
    }

    private func corner(_ tops: Tops) -> some View {
        let whereabouts = model.whereabouts
        return MapCorner(
            map: frame.map,
            // The rain map goes here, once there is one: `isPage || frame.tab != .find ? nil : { … }`.
            rain: nil,
            locate: locate, isLooking: whereabouts.isLooking,
            asksWhere: whereabouts.place == nil || frame.map.isPlaceOutOfSight,
            whole: isPage && frame.map.isMoved && frame.map.camera != .free ? { frame.map.frameAgain() } : nil
        )
        .padding(.top, tops.status + 2).padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .modifier(FadesUnder(height: frame.sheet.height, screen: tops.screen))
        .opacity(frame.isPutAway ? 0 : 1)
        .accessibilityHidden(frame.isPutAway || frame.sheet.stop == .tall)
    }

    private func locate() {
        if model.whereabouts.place != nil { frame.map.goToPlace() }
        Task {
            await model.whereabouts.look(asking: true)
            frame.map.place = model.whereabouts.place
            if model.whereabouts.issue != nil { frame.asksForLocation = true } else { frame.map.goToPlace() }
        }
    }

    // MARK: On the sheet

    /// Those under the one that is open stay as they are, so that the way back leads to the same place.
    private var screens: some View {
        ZStack(alignment: .top) {
            ForEach(Frame.Tab.allCases.filter { visited.contains($0) || $0 == frame.tab }, id: \.self) { tab in
                let isOpen = tab == frame.tab && !isPage
                Group {
                    switch tab {
                    case .find: FindView(edition: edition)
                    case .plan: PlanView(edition: edition)
                    case .hikes: HikesView(edition: edition)
                    }
                }
                .screen(isOpen)
            }
            ForEach(Array(frame.pages.enumerated()), id: \.offset) { index, page in
                PageView(page: page, edition: edition).id(page).screen(index == frame.pages.count - 1)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: frame.tab)
        .animation(.easeOut(duration: 0.2), value: frame.pages)
    }
}

extension View {
    /// Only the open one can be seen, touched, or read out.
    fileprivate func screen(_ isOpen: Bool) -> some View {
        opacity(isOpen ? 1 : 0).allowsHitTesting(isOpen).accessibilityHidden(!isOpen).environment(\.isOpen, isOpen)
    }
}

/// One page on top of a tab. A view of its own, so that it follows the model: a route is opened in the moment it is saved.
struct PageView: View {
    let page: Frame.Page
    let edition: Edition?
    @Environment(AppModel.self) private var model

    var body: some View {
        switch page {
        case .hike(let id): if let edition { HikeView(id: id, edition: edition) }
        case .walked(let recording):
            // It can have come into Apple Health since it was opened.
            SavedHikeView(recording: model.recordings.first { $0.id == recording.id } ?? recording, edition: edition)
        case .route(let id):
            if let edition, let plan = model.routes.first(where: { $0.id == id }) {
                RouteView(plan: plan, edition: edition)
            }
        case .opened:
            if let edition, let opened = model.opened {
                RouteView(plan: opened.plan, edition: edition, opened: opened)
            }
        case .settings: if let edition { SettingsView(edition: edition) }
        case .maps: if let edition { MapsView(edition: edition) }
        }
    }
}

/// The scale and the credit, on the edge of the sheet. A view of its own, as it reads the height.
private struct Under: View {
    let frame: Frame
    let tops: FrameView.Tops
    let credit: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let isAway = frame.isPutAway
        let floor = isAway ? tops.home - 14 : tops.bar + (frame.hasTrailhead ? Trailhead.height + 8 : 0)
        UnderMap(map: frame.map, pace: model.paces.pace, hasScale: !isAway, credit: credit)
            .modifier(Rides(height: isAway ? 0 : frame.sheet.height) { -max($0, floor) - 10 })
            .modifier(FadesUnder(height: isAway ? 0 : frame.sheet.height, screen: tops.screen))
            .accessibilityHidden(!isAway && frame.sheet.stop == .tall)
    }
}

/// Goes before a sheet that is nearly at its tallest could cover it.
private struct FadesUnder: ViewModifier, @MainActor Animatable {
    var height: Double
    let screen: Double

    var animatableData: Double {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(min(max((0.8 - height / screen) / 0.08, 0), 1))
    }
}

/// The sheet with the screens on it. It has always the height it can have at most, so that nothing in it is laid out while
/// it moves.
private struct TheSheet<Screens: View>: View {
    let frame: Frame
    let tops: FrameView.Tops
    @ViewBuilder let screens: Screens
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    var body: some View {
        let sheet = frame.sheet
        let isHidden = frame.isPutAway || sheet.stop == .low && !sheet.isDragged && sheet.heights.low == 0
        // Whoever goes through it element by element gets only what is in sight, and scrolling brings the rest.
        let fits = hasVoiceOver || hasSwitchControl
        let room = fits ? sheet.heights[max(sheet.stop, .half)] : sheet.heights.tall
        VStack(spacing: 0) {
            SheetHandle(sheet: sheet)
            screens
                .environment(\.sheetRoom, SheetRoom(height: room - 20, isWhole: !fits, home: tops.home, bar: tops.bar))
                .frame(height: max(room - 20, 0), alignment: .top)
            Spacer(minLength: 0)
        }
        .frame(height: max(sheet.heights.tall, 0), alignment: .top)
        .background(alignment: .top) {
            // Longer than the sheet, for a finger that pulls it further than it goes.
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).fill(.paper)
                .frame(height: sheet.heights.tall + 200)
                .shadow(color: .black.opacity(0.2), radius: 10, y: -2)
        }
        .gesture(SheetDrag(sheet: sheet))
        .modifier(
            Rides(height: frame.isPutAway ? -30 : sheet.height, place: { sheet.heights.tall - $0 }) {
                sheet.onScreen = max($0, 0)
            }
        )
        .accessibilityHidden(isHidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet")
    }
}

/// The bar, and what fades the list under it.
private struct Bottom: View {
    let frame: Frame
    let edge: Double
    let go: (Frame.Tab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLow = frame.sheet.stop == .low
        let isAway = !frame.pages.isEmpty || frame.isPutAway
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .init(x: 0.5, y: 0.5))
                .frame(height: edge + Bar.height + 34)
                .opacity(isLow || frame.sheet.isDragged && frame.sheet.height < 200 ? 0 : 1)
                .allowsHitTesting(false)
            Bar(tab: frame.tab, isLow: isLow, found: frame.found, go: go)
                .gesture(SheetDrag(sheet: frame.sheet, fromBar: true))
                .padding(.horizontal, Bar.edge).padding(.bottom, edge)
        }
        .offset(y: isAway && !reduceMotion ? edge + Bar.height + 40 : 0)
        .opacity(isAway ? 0 : 1)
        .allowsHitTesting(!isAway)
        .accessibilityHidden(isAway)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.36), value: isAway)
        .animation(.easeOut(duration: 0.2), value: isLow)
    }
}

/// Who made the map, in full.
private struct CreditSheet: View {
    let edition: Edition
    let done: () -> Void

    var body: some View {
        AskSheet(
            title: "About the map",
            texts: [
                "© OpenStreetMap contributors. The map is made with Protomaps, and the hills with heights from Mapterhorn.",
                edition.attribution,
            ]
        ) { Button("Done", action: done).buttonStyle(.main) }
    }
}
