import SwiftUI
import TrailKit

/// The map, the sheet over it and the bar over both. Everything the app shows is in here.
struct FrameView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    /// The tabs that were opened. They stay as the hiker left them.
    @State private var visited: Set<Frame.Tab> = [.find]
    @State private var showsCredit = false

    private var frame: Frame { model.frame }
    /// Something is on top of the tabs, and the bar isn't there.
    private var isPage: Bool { !frame.pages.isEmpty || frame.isHiking }

    var body: some View {
        GeometryReader { space in
            let screen = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
            let bar = max(Bar.edge, space.safeAreaInsets.bottom - 8)
            let tops = Tops(
                width: space.size.width, screen: screen, status: space.safeAreaInsets.top,
                home: space.safeAreaInsets.bottom,
                bar: isPage ? 0 : bar + Bar.height)
            ZStack(alignment: .bottom) {
                map(tops)
                UnderClock(height: space.safeAreaInsets.top - 12).frame(maxHeight: .infinity, alignment: .top)
                corner(tops)
                if let session = model.session, frame.isHiking {
                    // Read out before anything else.
                    HikeBand(session: session, tops: tops).id(session.id).accessibilitySortPriority(1)
                }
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
        // During a hike the numbers can be pulled up from where they are alone.
        .onChange(of: frame.sheet.stop) {
            if frame.sheet.stop > .low { frame.map.isChoosing = false }
            if frame.isHiking, frame.sheet.stop > .low { frame.isPutAway = false }
        }
        // With the sheet down there is room for the choice, and enough of the map to see what it does.
        .onChange(of: frame.map.isChoosing) {
            if frame.map.isChoosing, frame.sheet.stop > .low { frame.sheet.settle(at: .low) }
        }
        // A warning comes, or another screen.
        .onChange(of: frame.band.isWide) { frame.map.isChoosing = false }
        .onChange(of: frame.pages) { frame.map.isChoosing = false }
        .onChange(of: frame.tab) { frame.map.isChoosing = false }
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
                if frame.isHiking, frame.isPutAway { frame.sheet.settle(at: .low) }
            }
        }
        .sheet(isPresented: $showsCredit) { CreditSheet(edition: edition) { showsCredit = false } }
    }

    /// Heights of the screen and of what is always on it, points from the bottom.
    struct Tops: Equatable {
        var width: Double
        var screen: Double
        var status: Double
        var home: Double
        /// The upper edge of the bar. 0 without one.
        var bar: Double
    }

    private func heights(_ tops: Tops) -> SheetModel.Heights {
        if frame.isHiking {
            // What is happening now stays in sight over the sheet at its tallest.
            let tall = tops.screen - max(frame.band.bottom, tops.status + 44) - 10
            let half = min(tops.screen * 0.6, tall - 20)
            let numbers = frame.lowPage - frame.lowDock + max(tops.home - 16, 0)
            return SheetModel.Heights(
                low: min(max(frame.isPutAway ? numbers : frame.lowPage, 60), half - 20), half: half, tall: tall)
        }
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
            covered: UIEdgeInsets(
                top: max(tops.status, frame.band.bottom), left: 0, bottom: covered, right: 0), scene: frame.map.scene,
            place: frame.map.place, kind: MapKind.choice.value, isMetric: Units.isMetric
        )
        // Hidden in any other way, MapLibre’s own "Map, zoom 17x" was still there.
        .accessibilityRepresentation { EmptyView() }
        .overlay {
            // Under the band, which is read out first: of two in the same place a finger finds the one that comes later.
            Color.clear.allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(frame.map.scene.label)
                .accessibilityIdentifier("map")
                .padding(.top, frame.band.bottom)
        }
    }

    private func corner(_ tops: Tops) -> some View {
        let whereabouts = model.whereabouts
        return Corner(frame: frame, tops: tops) {
            if let session = model.session, frame.isHiking {
                let count = hikeButtons(tops)
                MapCorner(
                    map: frame.map, isPutAway: frame.isPutAway, isOnTrail: true, hasCompass: count > 1,
                    kindsRoom: count > 2 ? kindsRoom(tops, bottom: frame.lowPage) : nil, kindsFade: fade(1, tops),
                    locate: { frame.map.frameAgain() }, locateFades: fade(count - 1, tops),
                    isWithMe: frame.map.isWithTheHiker,
                    whole: frame.map.isMoved
                        ? MapArea(
                            around: (session.hike.hasNoTrail ? session.tracker.path : session.hike.lines).joined()
                        ).map { area in { frame.map.go(to: area) } } : nil)
            } else {
                MapCorner(
                    map: frame.map, isPutAway: frame.isPutAway,
                    rain: isPage || frame.tab != .find ? nil : { frame.open(.rain(nil), at: .low) },
                    kindsRoom: frame.pages.last?.hasOwnMap == true
                        ? nil
                        : kindsRoom(tops, bottom: max(tops.bar, frame.sheet.heights[min(frame.sheet.stop, .half)])),
                    locate: locate, isLooking: whereabouts.isLooking && whereabouts.place == nil,
                    isWithMe: frame.map.isPlaceInTheMiddle,
                    whole: isPage && frame.map.isMoved && ![.free, .here].contains(frame.map.camera)
                        ? { frame.map.frameAgain() } : nil,
                    list: frame.drawing == nil
                        ? nil : { frame.sheet.settle(at: frame.sheet.stop == .low ? frame.sheet.opening : .low) },
                    showsList: frame.sheet.stop != .low)
            }
        }
    }

    /// Beside the buttons, and from the second of them down to the scale and the credit, which stay in sight.
    private func kindsRoom(_ tops: Tops, bottom: Double) -> CGSize {
        CGSize(width: tops.width - 76, height: max(tops.screen - tops.status - 52 - bottom - 60, 160))
    }

    /// During a hike, the compass and the credit under it.
    fileprivate static func hikeRoom(_ frame: Frame, _ tops: Tops) -> Double {
        (frame.band.isWide ? frame.band.bottom : tops.status) + 84
    }

    /// How many of the three buttons there is room for during a hike: the way back to the hiker goes first, then the compass.
    private func hikeButtons(_ tops: Tops) -> Int {
        let stop = frame.sheet.stop
        // As much as before a tap on the map leaves only the numbers, so that nothing moves.
        let sheet = stop == .low ? frame.lowPage : frame.sheet.heights[stop]
        let left = tops.screen - sheet - Self.hikeRoom(frame, tops)
        return min(max(Int(left / Self.button) + 1, 1), 3)
    }

    /// The buttons go one after the other as the sheet comes up, the lowest first.
    private func fade(_ place: Int, _ tops: Tops) -> FadesUnder {
        FadesUnder(
            sheet: frame.sheet, screen: tops.screen, room: Self.hikeRoom(frame, tops) + Double(place) * Self.button)
    }

    /// With the space to the next one.
    private static let button = OnMapCircle.touch + MapCorner.space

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
                PageView(page: page, edition: edition).id(page)
                    .screen(index == frame.pages.count - 1 && !frame.isHiking)
                    .transformEnvironment(\.sheetRoom) { $0.bar = 0 }
                    .transition(.opacity)
            }
            if let session = model.session, frame.isHiking {
                FollowView(session: session, edition: edition).id(session.id).screen(true)
                    .transformEnvironment(\.sheetRoom) { $0.bar = 0 }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: frame.tab)
        .animation(.easeOut(duration: 0.2), value: frame.pages)
        .animation(.easeOut(duration: 0.2), value: frame.isHiking)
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
        case .saved(let recording):
            SavedHikeView(
                recording: model.recordings.first { $0.id == recording.id } ?? recording, edition: edition, isNew: true)
        case .send(let recording): SendHikeView(recording: recording)
        case .route(let id):
            if let edition, let plan = model.routes.first(where: { $0.id == id }) {
                RouteView(plan: plan, edition: edition)
            }
        case .opened:
            if let edition, let opened = model.opened {
                RouteView(plan: opened.plan, edition: edition, opened: opened)
            }
        case .publish(let id):
            if let edition, let plan = model.routes.first(where: { $0.id == id }) {
                PublishView(plan: plan, edition: edition)
            }
        case .sendPhotos(let recording): if let edition { SendPhotosView(recording: recording, edition: edition) }
        case .checkPhotos(let photos): if let edition { CheckPhotosView(photos: photos, edition: edition) }
        case .hikerRoute(let id): if let edition { HikerRouteView(id: id, edition: edition) }
        case .hikerRoutes(let word): HikerRoutesView(word: word)
        case .draw(let drawing): if let edition { DrawView(drawing: drawing, edition: edition) }
        case .settings: if let edition { SettingsView(edition: edition) }
        case .maps(let region): if let edition { MapsView(edition: edition, picked: region) }
        case .pace: PaceView()
        case .units: UnitsView()
        case .kinds: MapKindView()
        case .warnings: WarningsView()
        case .health: HealthView()
        case .watch: if let edition { WatchView(edition: edition) }
        case .data: DataView()
        case .published: PublishedView()
        case .sentPhotos: SentPhotosView(edition: edition)
        case .help: HelpView()
        case .about: if let edition { AboutView(edition: edition) }
        case .licenses: LicensesView()
        case .rain(let spot): RainView(spot: spot, sight: model.frame.map.sight)
        }
    }
}

/// What is in the upper right corner, while there is room for it. A view of its own, as it reads the height.
private struct Corner<Things: View>: View {
    let frame: Frame
    let tops: FrameView.Tops
    @ViewBuilder let things: Things

    private var hikeRoom: Double? { frame.isHiking ? FrameView.hikeRoom(frame, tops) : nil }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            things.modifier(FadesUnder(sheet: frame.isPutAway ? nil : frame.sheet, screen: tops.screen, room: hikeRoom))
        }
        .padding(.top, frame.band.isWide ? frame.band.bottom + 4 : tops.status + 2).padding(.trailing, 6)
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
        let floor =
            isAway ? tops.home - 14 : tops.bar + (frame.hasTrailhead || frame.hasOffer ? Trailhead.height + 8 : 0)
        UnderMap(map: frame.map, pace: model.paces.pace, hasScale: !isAway, credit: credit)
            // During a hike the numbers are still there.
            .offset(y: -max(isAway && !frame.isHiking ? 0 : frame.sheet.height, floor) - 10)
            .modifier(
                FadesUnder(
                    sheet: isAway ? nil : frame.sheet, screen: tops.screen,
                    room: frame.isHiking ? frame.band.bottom + 56 : nil))
    }
}

/// Goes before a sheet that is nearly at its tallest could cover it.
struct FadesUnder: ViewModifier {
    let sheet: SheetModel?
    let screen: Double
    /// How far down it goes with the sheet at its highest, points from the top. During a hike the band is there too, and
    /// with the largest text there can be hardly any map between the two.
    var room: Double?

    func body(content: Content) -> some View {
        let height = sheet?.height ?? 0
        let share = min((0.8 - height / screen) / 0.08, room.map { (screen - height - $0) / 12 + 1 } ?? 1)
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
        content.offset(y: sheet.heights.tall - (frame.isPutAway && !frame.isHiking ? -30 : sheet.height))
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

    /// A UI test can't turn VoiceOver on.
    private static var isTested: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "asWithVoiceOver")
        #else
            false
        #endif
    }

    var body: some View {
        let sheet = frame.sheet
        let isHidden =
            frame.isPutAway && !frame.isHiking || sheet.stop == .low && !sheet.isDragged && sheet.heights.low == 0
        // Whoever goes through it element by element gets only what is in sight, and scrolling brings the rest.
        let fits = hasVoiceOver || hasSwitchControl || Self.isTested
        // At its lowest too, or its buttons would be below the screen. Behind the bar nothing of it is in sight.
        let low = sheet.heights.low
        let room =
            !fits ? sheet.heights.tall : sheet.stop == .low && low > 0 ? low : sheet.heights[max(sheet.stop, .half)]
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
        let isAway = !frame.pages.isEmpty || frame.isPutAway || frame.isHiking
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
                "© OpenStreetMap contributors. The map is made with Protomaps, and the hills and height lines with heights from Mapterhorn. Those come from a model of the ground, so they are about right and not exact.",
                edition.attribution,
            ]
        ) { Button("Done", action: done).buttonStyle(.main) }
    }
}
