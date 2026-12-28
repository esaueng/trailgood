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
                TheSheet(frame: frame, tops: tops, bar: bar + Bar.height) { screens }
                if frame.tab == .find, !isPage {
                    MapOffer(bottom: tops.bar + 8)
                    Trailhead(edition: edition, bottom: tops.bar + 8)
                }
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
            frame.map.onPlace = { place, reach in
                guard let drawing = frame.drawing else { return false }
                drawing.tap(place, reach: reach, on: frame.map, of: edition)
                return true
            }
            frame.map.onBareMap = { _ in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.36)) { frame.isPutAway.toggle() }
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
        // Where the status bar is small, not up to it: iOS takes a pull that begins less than 40 points from the top for
        // Notification Center, and the handle has to be below that.
        let tall = tops.screen - max(tops.status + 2, 36)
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
    }

    private func corner(_ tops: Tops) -> some View {
        let whereabouts = model.whereabouts
        return Corner(frame: frame, tops: tops) {
            MapCorner(
                map: frame.map,
                // The rain map goes here, once there is one: `isPage || frame.tab != .find ? nil : { … }`.
                rain: nil,
                locate: locate, isLooking: whereabouts.isLooking,
                asksWhere: whereabouts.place == nil || frame.map.isPlaceOutOfSight,
                whole: isPage && frame.map.isMoved && ![.free, .here].contains(frame.map.camera)
                    ? { frame.map.frameAgain() } : nil,
                list: frame.drawing == nil
                    ? nil : { frame.sheet.settle(at: frame.sheet.stop == .low ? frame.sheet.opening : .low) },
                showsList: frame.sheet.stop != .low)
        }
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
                    .transformEnvironment(\.sheetRoom) { $0.bar = 0 }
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
        environment(\.isOpen, isOpen).accessibilityHidden(!isOpen).allowsHitTesting(isOpen).opacity(isOpen ? 1 : 0)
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
        case .draw(let drawing): if let edition { DrawView(drawing: drawing, edition: edition) }
        case .settings: if let edition { SettingsView(edition: edition) }
        case .maps(let region): if let edition { MapsView(edition: edition, picked: region) }
        case .pace: PaceView()
        case .units: UnitsView()
        case .warnings: WarningsView()
        case .health: HealthView()
        case .watch: if let edition { WatchView(edition: edition) }
        case .data: DataView()
        case .help: HelpView()
        case .about: if let edition { AboutView(edition: edition) }
        case .licenses: LicensesView()
        }
    }
}

/// What is in the upper right corner, while there is room for it. A view of its own, as it reads the height.
private struct Corner<Things: View>: View {
    let frame: Frame
    let tops: FrameView.Tops
    @ViewBuilder let things: Things

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if !frame.isPutAway {
                things.modifier(FadesUnder(sheet: frame.sheet, screen: tops.screen))
                    .transition(.opacity)
            }
        }
        .padding(.top, tops.status + 2).padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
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
        let floor = isAway ? tops.home - 14 : tops.bar + (frame.hasTrailhead || frame.hasOffer ? Trailhead.height + 8 : 0)
        UnderMap(map: frame.map, pace: model.paces.pace, hasScale: !isAway, credit: credit)
            .offset(y: -max(isAway ? 0 : frame.sheet.height, floor) - 10)
            .modifier(FadesUnder(sheet: isAway ? nil : frame.sheet, screen: tops.screen))
    }
}

/// Goes before a sheet that is nearly at its tallest could cover it.
private struct FadesUnder: ViewModifier {
    let sheet: SheetModel?
    let screen: Double

    func body(content: Content) -> some View {
        let share = (0.8 - (sheet?.height ?? 0) / screen) / 0.08
        // Not there at all when nobody can see it.
        if share > 0 { content.opacity(min(share, 1)) }
    }
}

/// Where the sheet is. By itself, so that nothing on the sheet is asked again for every frame it moves: only its place
/// changes, and nothing is laid out again.
private struct RidesUp: ViewModifier {
    let frame: Frame

    func body(content: Content) -> some View {
        let sheet = frame.sheet
        content.offset(y: sheet.heights.tall - (frame.isPutAway ? -30 : sheet.height))
    }
}

/// The sheet with the screens on it. It has always the height it can have at most, so that nothing in it is laid out while
/// it moves.
private struct TheSheet<Screens: View>: View {
    let frame: Frame
    let tops: FrameView.Tops
    /// The upper edge of the bar. A tab keeps the room for it also under a page, or its list would jump.
    let bar: Double
    @ViewBuilder let screens: Screens
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl
    /// It has gone down all the way, and isn't there for anyone.
    @State private var isGone = true

    var body: some View {
        let sheet = frame.sheet
        let isHidden = frame.isPutAway || sheet.stop == .low && !sheet.isDragged && sheet.heights.low == 0
        // Whoever goes through it element by element gets only what is in sight, and scrolling brings the rest.
        let fits = hasVoiceOver || hasSwitchControl
        let room = fits ? sheet.heights[max(sheet.stop, .half)] : sheet.heights.tall
        VStack(spacing: 0) {
            if isHidden, isGone { Color.clear.frame(height: 20) } else { SheetHandle(sheet: sheet) }
            screens
                .environment(\.sheetRoom, SheetRoom(height: room - 20, isWhole: !fits, home: tops.home, bar: bar))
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
        .modifier(RidesUp(frame: frame))
        .opacity(isHidden && isGone ? 0 : 1)
        .accessibilityHidden(isHidden)
        .task(id: isHidden) {
            if isHidden { try? await Task.sleep(for: .milliseconds(500)) }
            if !Task.isCancelled { isGone = isHidden }
        }
    }
}

/// The list fades out behind the bar, once there is a list.
private struct FadesList: View {
    let sheet: SheetModel
    let height: Double

    var body: some View {
        let isLow = sheet.stop == .low && !sheet.isDragged || sheet.isDragged && sheet.height < 200
        LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .init(x: 0.5, y: 0.5))
            .frame(height: height)
            .opacity(isLow ? 0 : 1)
            .animation(.easeOut(duration: 0.2), value: isLow)
            .allowsHitTesting(false)
    }
}

/// The bar, and what is behind it.
private struct Bottom: View {
    let frame: Frame
    let edge: Double
    let go: (Frame.Tab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLow = frame.sheet.stop == .low
        let isAway = !frame.pages.isEmpty || frame.isPutAway
        ZStack(alignment: .bottom) {
            if !isAway {
                ZStack(alignment: .bottom) {
                    FadesList(sheet: frame.sheet, height: edge + Bar.height + 34)
                    Bar(tab: frame.tab, isLow: isLow, found: frame.found, go: go)
                        .gesture(SheetDrag(sheet: frame.sheet, fromBar: true))
                        .padding(.horizontal, Bar.edge).padding(.bottom, edge)
                }
                .transition(reduceMotion ? .opacity : .offset(y: edge + Bar.height + 40).combined(with: .opacity))
            }
        }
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
