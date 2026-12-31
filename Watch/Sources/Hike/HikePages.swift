import SwiftUI
import TrailKit

/// The watch during a hike, and what was saved once it is over.
struct HikePages: View {
    let session: HikeSession

    var body: some View {
        WholeScreen {
            Dimmable { isDimmed in
                if session.isSaved {
                    SavedView(session: session)
                } else {
                    HikeUnderWay(session: session, isDimmed: isDimmed)
                }
            }
        }
    }
}

/// Its content has all of the screen, and knows how large that is.
struct WholeScreen<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { space in
            let size = CGSize(
                width: space.size.width + space.safeAreaInsets.leading + space.safeAreaInsets.trailing,
                height: space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom)
            content
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
                .environment(\.screen, WatchScreen(size: size))
        }
        .background(.black)
    }
}

private struct HikeUnderWay: View {
    let session: HikeSession
    let isDimmed: Bool
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var side = Side.hike
    /// The one that is in front, or gets there as the hiker turns the crown.
    @State private var page = Page.hike
    /// The page to go to by itself, and how often one was. It is there at once.
    @State private var sent = Sent()
    /// The hiker is turning the pages, or they still move from that.
    @State private var isTurning = false
    @FocusState private var hasCrown: Bool
    @State private var over: Over?
    @State private var question: Question?
    @State private var ground: MapGround
    @State private var loud = Loudness()
    /// These pages, among those of the hike that are on the screen.
    @State private var viewer = UUID()
    /// Only so that the screen is drawn when a warning has been on it for long enough.
    @State private var looks = 0
    @State private var still = StillFace()

    private enum Side { case buttons, hike }
    private enum Page: Hashable { case hike, climb, numbers }
    private struct Sent: Equatable {
        var page = Page.hike
        var count = 0
    }
    /// In place of all pages.
    private enum Over { case map, choice }
    private enum Question: Identifiable {
        case end, tiny
        var id: Self { self }
    }

    init(session: HikeSession, isDimmed: Bool) {
        (self.session, self.isDimmed) = (session, isDimmed)
        _ground = State(initialValue: MapGround(session.hike))
    }

    // MARK: What there is to say

    private var isPaused: Bool { session.recording.isPaused }

    private var text: WristText {
        session.issue.flatMap { isPaused ? nil : WristText($0) }
            ?? WristText(session.guidance, session.estimate, facing: session.facing)
    }

    private var now: Double { Date.now.timeIntervalSince1970 }
    private var isLost: Bool { session.issue != nil || [.gpsLost, .finding].contains(session.guidance.now) }

    private func words(_ text: WristText) -> HikeWords {
        guard session.issue == nil else { return HikeWords(text, nil, nil) }
        return HikeWords(
            text, session.guidance, session.estimate, closedIn: session.closedIn,
            lastSeen: session.tracker.lastFix.map { now - $0.t })
    }

    private var map: HikeMap {
        let (tracker, guidance) = (session.tracker, session.guidance)
        var map = HikeMap(ground: ground, walked: tracker.path, ahead: session.ahead)
        map.back = guidance.showsWayBack ? guidance.wayBack?.line ?? [] : []
        map.me = tracker.lastFix.map { DrawnMap.Me(place: $0.coordinate, facing: session.facing, isOld: isLost) }
        // Only where it says which way to go, too.
        if case .offTrail(.toward) = guidance.now, !isLost { map.toTrail = tracker.nearest?.coordinate }
        return map
    }

    private func face(_ text: WristText, _ look: Loudness.Look) -> HikeFace {
        var face = HikeFace(words: words(text), problems: model.problems, map: map)
        face.edge = look == .edge ? text.tone : nil
        (face.line, face.hill) = (session.line, session.hill?.shape)
        if session.guidance.showsWayBack, session.wantsWayBack {
            if let way = session.wayOnLine { face.way = way } else { face.line = nil }
        }
        (face.isHere, face.isDimmed) = (!isLost, isDimmed)
        return still.face(face)
    }

    private var wrong: Wrong? { session.issue == nil && !isPaused ? Wrong(session.guidance, text) : nil }

    /// Something else than the hike screen is in front, so a warning that comes now hasn't been seen. While the iPhone is asked
    /// (`isWaiting`) nothing is: the screen only takes no taps then.
    private var isCovered: Bool {
        side != .hike || page != .hike || over != nil || question != nil || session.farAway != nil
            || model.companion.lateEnd != nil || model.isAsking
    }

    private func noted(at now: Double) -> Loudness {
        var loud = loud
        loud.note(
            wrong?.what, adding: wrong?.closed, stays: wrong?.stays ?? false,
            isSeen: phase == .active && !isDimmed && !isCovered, at: now)
        return loud
    }

    // MARK: The screen

    var body: some View {
        let text = text
        let look = noted(at: now).look(at: now)
        ZStack {
            Color.black
            if isPaused {
                if over == .map { bigMap(text, look) } else { paused(text) }
            } else {
                switch over {
                case .map: bigMap(text, look)
                case .choice:
                    HikeScreenPicker(face: face(text, look), chosen: HikeScreen.choice.value.screen) { over = nil }
                case nil: pages(text, look)
                }
            }
        }
        .frame(width: screen.width, height: screen.height)
        .disabled(model.companion.isWaiting)
        .onChange(of: text.title) { if !isPaused { AccessibilityNotification.Announcement(text.spoken).post() } }
        // The next thing to know is on the hike screen.
        .onChange(of: isPaused) { goToTheHike() }
        .onChange(of: wrong, initial: true) { old, wrong in
            note()
            guard let wrong, loud.look(at: now) == .whole else { return }
            let isNew = old?.what != wrong.what || old == wrong
            guard isNew || wrong.closed != nil else { return }
            // It is never missed because of what else is on the screen. A question of the iPhone stays, and the warning waits.
            goToTheHike()
            question = nil
            // The title is the same as before.
            if !isNew { AccessibilityNotification.Announcement(text.spoken).post() }
        }
        .onChange(of: isDimmed) { note() }
        .onChange(of: isCovered) { note() }
        .onChange(of: model.hikeCalls) {
            question = nil
            goToTheHike()
        }
        // Whoever asks for the way back has dealt with it.
        .onChange(of: session.wantsWayBack) { if session.wantsWayBack, wrong?.stays == true { loud.settle() } }
        .onChange(of: phase, initial: true) {
            session.watch(phase == .active, by: viewer)
            note()
            if phase == .active { return }
            session.flush()
            goToTheHike()
        }
        .task(id: loud) {
            guard let rest = loud.rest(at: now) else { return }
            try? await Task.sleep(for: .seconds(rest + 0.05))
            if !Task.isCancelled { looks += 1 }
        }
        .background { Text("\(looks)").hidden().accessibilityHidden(true) }
        .onDisappear { session.watch(false, by: viewer) }
        // Without a trail the map is of what is around the hiker.
        .onChange(of: session.hike.hasNoTrail ? session.around?.middle ?? session.tracker.start : nil, initial: true) {
            if let place = $1 { ground = MapGround(session.shown(withTrails: true), from: place) }
        }
        // More of the trail has turned out to be closed.
        .onChange(of: session.closures) { ground = MapGround(session.hike) }
        .sheet(item: $question) { ask($0) }
        .sheet(
            isPresented: Binding {
                model.companion.lateEnd != nil
            } set: {
                // Put away without an answer the hike goes on: nothing is lost by that.
                if !$0 { model.companion.answer(keeps: true) }
            }
        ) {
            QuestionView(question: .endedThere(model.companion.lateEnd)) {
                Button("Keep hiking") { model.companion.answer(keeps: true) }.buttonStyle(.main)
                Button("End hike") { model.companion.answer(keeps: false) }.buttonStyle(.outline)
            }
        }
        .sheet(
            isPresented: Binding {
                session.farAway != nil
            } set: {
                if !$0 { session.farAway = nil }
            }
        ) {
            QuestionView(question: .startedTooFar(session.farAway)) {
                Button("Stop this hike") {
                    session.farAway = nil
                    model.discard()
                }
                .buttonStyle(.main)
                Button("Keep hiking") { session.farAway = nil }.buttonStyle(.outline)
            }
        }
    }

    private func note() { loud = noted(at: now) }

    private func goToTheHike() {
        (side, over) = (.hike, nil)
        go(to: .hike)
    }

    private func go(to page: Page) {
        self.page = page
        sent = Sent(page: page, count: sent.count + 1)
    }

    // MARK: Pages

    private var hasClimb: Bool { session.hill != nil && session.line != nil }
    private var pageList: [Page] { hasClimb ? [.hike, .climb, .numbers] : [.hike, .numbers] }

    @ViewBuilder private func pages(_ text: WristText, _ look: Loudness.Look) -> some View {
        if isDimmed {
            // Nothing else is drawn, and nothing moves.
            onlyWords(text, look)
        } else {
            TabView(selection: $side) {
                buttons(PageWarning(words(text), isWrong: look != .none)).tag(Side.buttons)
                hikePages(text, look).tag(Side.hike)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .digitalCrownAccessory(.hidden)
            .ignoresSafeArea()
        }
    }

    private func onlyWords(_ text: WristText, _ look: Loudness.Look) -> some View {
        hikeScreen(text, look).accessibilityElement().accessibilityLabel(words(text).spoken)
            .accessibilityIdentifier("face")
    }

    private func hikePages(_ text: WristText, _ look: Loudness.Look) -> some View {
        let warning = PageWarning(words(text), isWrong: look != .none)
        return ScrollViewReader { pages in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    hike(text, look).frame(width: screen.width, height: screen.height).id(Page.hike)
                    if hasClimb, let hill = session.hill, let line = session.line {
                        ClimbPage(
                            hill: hill, line: line, left: session.climbLeft, isHere: !isLost, warning: warning
                        ).frame(width: screen.width, height: screen.height).id(Page.climb)
                    }
                    NumbersPage(session: session, heart: model.heart, warning: warning)
                        .frame(width: screen.width, height: screen.height).id(Page.numbers)
                }
                .scrollTargetLayout()
            }
            .onChange(of: sent) { pages.scrollTo(sent.page, anchor: .top) }
            // It begins at the top again after the screen was dim.
            .onAppear { if page != .hike { pages.scrollTo(page, anchor: .top) } }
        }
        // One page for each turn of the crown, however far that is: each watchOS counts it differently. The pages only say
        // where they are. With `scrollPosition(id:)` the next one ends the turn and begins another, which goes one too far.
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .onScrollPhaseChange { _, phase in isTurning = [.tracking, .interacting, .decelerating].contains(phase) }
        .onScrollGeometryChange(for: Int.self) { shown in
            Int((shown.contentOffset.y / max(shown.containerSize.height, 1)).rounded())
        } action: { _, place in
            if isTurning, pageList.indices.contains(place) { page = pageList[place] }
        }
        .sensoryFeedback(.selection, trigger: page) { _, _ in isTurning }
        .focused($hasCrown)
        .onChange(of: side, initial: true) { hasCrown = side == .hike }
        .scrollIndicators(.never)
        .ignoresSafeArea()
        .overlay {
            if look != .whole || page != .hike {
                let isRinged = page == .hike && (HikeScreen.choice.value.screen == .ring || look == .edge)
                PageDots(
                    count: pageList.count, current: pageList.firstIndex(of: page) ?? 0,
                    side: isRinged ? screen.between(13, 15) : 5
                )
                .padding(.bottom, screen.height * 0.16)
            }
        }
    }

    // MARK: The hike screen

    /// What is on it, without anything to tap.
    @ViewBuilder private func hikeScreen(_ text: WristText, _ look: Loudness.Look) -> some View {
        if look == .whole {
            TrailFace(text: text, problems: model.problems) {}
        } else if asksToEnd {
            TrailFace(text: text, problems: model.problems, ring: ring(text)) {}
        } else {
            HikeLook(look: HikeScreen.choice.value.screen, face: face(text, look))
        }
    }

    private func ring(_ text: WristText) -> RingView.Shown {
        var face = HikeFace(words: words(text), map: map)
        face.line = session.line
        return face.ring
    }

    private func hike(_ text: WristText, _ look: Loudness.Look) -> some View {
        Group {
            if look == .whole, wrong?.stays == true {
                TrailFace(text: text, problems: model.problems) { closedButton }
            } else if asksToEnd {
                TrailFace(text: text, problems: model.problems, ring: ring(text), mood: .bright) {
                    // The second tap is in the question.
                    Button("End hike") { question = .end }
                        .buttonStyle(.main).handGestureShortcut(.primaryAction)
                }
            } else {
                hikeScreen(text, look)
            }
        }
        .contentShape(.rect)
        // A button in the words is what there is to tap then. On watchOS 26 a tap on it would open the map as well.
        .gesture(
            TapGesture().onEnded {
                // Read, it makes room for the map.
                if look == .whole, wrong?.stays == false { loud.settle() } else { over = .map }
            }, including: hasButton(look) ? .subviews : .all
        )
        .onLongPressGesture(minimumDuration: 0.5) { if look != .whole, !asksToEnd { over = .choice } }
        .background {
            // For the double tap, which the main button on another page would not get.
            if !asksToEnd, page == .hike, side == .hike, let main {
                Button(main.name, action: main.action)
                    .handGestureShortcut(.primaryAction)
                    .buttonStyle(.plain).foregroundStyle(.clear).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: hasButton(look) ? .contain : .ignore)
        .accessibilityLabel(words(text).spoken)
        .accessibilityIdentifier("face")
        .accessibilityAction(named: "Map") { over = .map }
        .accessibilityActions {
            if let main { Button(main.name, action: main.action) }
            if hasClimb { Button("Climb") { go(to: .climb) } }
            Button("Numbers") { go(to: .numbers) }
            Button("Pause or end") { side = .buttons }
            if look != .whole, !asksToEnd { Button("Change the hike screen") { over = .choice } }
        }
    }

    /// There is something to tap in the words themselves.
    private func hasButton(_ look: Loudness.Look) -> Bool {
        asksToEnd || look == .whole && wrong?.stays == true
    }

    /// Something closed always has one thing to do about it.
    private var closedButton: some View {
        Group {
            if let main, !session.wantsWayBack {
                Button(main.name, action: main.action)
            } else {
                Button("See the map") {
                    loud.settle()
                    // The other two have it on them.
                    if HikeScreen.choice.value.screen == .number { over = .map }
                }
            }
        }
        // A second line has no room under all that a warning says.
        .buttonStyle(MainButton(color: Color(hex: Shade.paper.dark), words: .lake, least: .xSmall))
    }

    private var asksToEnd: Bool {
        switch session.guidance.now {
        case .back, .routeEnd, .driving: session.issue == nil
        default: false
        }
    }

    /// The main button, as on the phone. Nil when there is no way back to ask for.
    private var main: (name: String, action: () -> Void)? {
        if session.issue != nil { return nil }
        if session.wantsWayBack, session.guidance.wayBack != nil {
            return ("Keep hiking", { session.lead(back: false) })
        }
        return session.guidance.offersWayBack ? ("Way back", { session.lead(back: true) }) : nil
    }

    @ViewBuilder private func bigMap(_ text: WristText, _ look: Loudness.Look) -> some View {
        if case .ready(let edition) = model.state {
            FullMap(
                edition: edition,
                hiking: .init(
                    map: map, edition: session.recording.edition, start: session.tracker.start,
                    edge: look == .none ? nil : text.tone.strong)
            ) { over = nil }
        }
    }

    // MARK: A break

    private func paused(_ text: WristText) -> some View {
        ZStack {
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        // Everybody knows it.
                        let side = screen.between(38, 54)
                        Sign.paused.image.scaledToFit().frame(width: side, height: side).accessibilityHidden(true)
                        if !isDimmed {
                            // They matter more than what a break is.
                            OneLine {
                                VStack(spacing: screen.between(5, 7)) {
                                    Button("Keep hiking") { model.goOn() }.buttonStyle(.main)
                                        .handGestureShortcut(.primaryAction)
                                    Button("End") { if session.isTiny { question = .tiny } else { model.end() } }
                                        .buttonStyle(.outline).accessibilityLabel("End hike")
                                }
                            }
                            .padding(.top, screen.between(4, 7))
                        }
                    }
                    // All that can be done is in sight, and no line under it is cut in two by the edge.
                    .frame(minHeight: isDimmed ? nil : screen.height - pausedTop - screen.between(12, 16))
                    if let note = text.note { Text(note).font(.line).tightLines().padding(.top, 10) }
                    ForEach(model.problems, id: \.self) {
                        Text($0).font(.line).foregroundStyle(.care).padding(.top, 8)
                    }
                    if !isDimmed {
                        SignButton(symbol: "map.fill", name: "See the map", width: 66, height: 44) { over = .map }
                            .padding(.top, 10)
                    }
                }
                .multilineTextAlignment(.center).foregroundStyle(isDimmed ? .soft : .ink)
                .padding(.horizontal, screen.between(15, 19))
                .padding(.bottom, 24)
            }
            .contentMargins(.top, pausedTop, for: .scrollContent)
            ClockGround()
            RingView(shown: pausedRing, mood: isDimmed ? .dimmed : .faded).equatable()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.spoken)
        .accessibilityIdentifier("face")
    }

    private var pausedTop: Double { screen.clock.maxY + (screen.isSmall ? 0 : 6) }

    private var pausedRing: RingView.Shown { session.line.map { .walk($0, .onward) } ?? .toward(turn: nil) }

    // MARK: Buttons

    /// - Parameter warning: What is wrong or closed. It stays in sight here too, as on the other pages.
    private func buttons(_ warning: PageWarning?) -> some View {
        let height = warning?.height(on: screen, textSize)
        let top = screen.clock.maxY + screen.between(3, 8) + (height ?? 0)
        return ScrollView {
            VStack(spacing: 0) {
                HikeButtons(
                    main: main.map { main in
                        HikeButtons.Main(
                            name: main.name, symbol: session.wantsWayBack ? "figure.walk" : "arrow.uturn.backward"
                        ) {
                            main.action()
                            side = .hike
                        }
                    }, height: screen.height - top - Self.foot
                ) {
                    model.pause()
                } end: {
                    question = .end
                }
                // At the lower edge, and what there is to read begins under it.
                PageDots(count: 2, current: 0, axis: .horizontal)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        if hasNotes {
                            Image(systemName: "chevron.compact.down").font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(.soft).padding(.trailing, screen.width * 0.2).accessibilityHidden(true)
                        }
                    }
                    .frame(height: Self.foot, alignment: .center)
                VStack(spacing: 7) { notes }.padding(.top, 4)
            }
            .padding(.horizontal, 10).padding(.bottom, hasNotes ? 24 : 0)
        }
        .contentMargins(.top, top, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea()
        .accessibilityIdentifier("buttons")
        .overlay { ClockGround(under: height) }
        .overlay { warning }
        .background(.black)
    }
    private static let foot = 15.0

    private var hasNotes: Bool {
        session.shown(withTrails: false).oldClosures() != nil || model.lostTrail != nil || model.companion.line != nil
            || model.healthProblem != nil || session.closureProblem != nil
    }

    /// What there is to know about the hike itself.
    @ViewBuilder private var notes: some View {
        if let text = session.closureProblem {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                MarkSign(mark: "!", color: .care)
                Text(text).font(.words).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("closed-somewhere")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let text = session.shown(withTrails: false).oldClosures() {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                MarkSign(mark: "!", color: .care)
                Text(text).font(.words).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("old-closures")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let text = model.lostTrail {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                MarkSign(mark: "!", color: .care)
                Text(text).font(.words).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lost-trail")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let line = model.companion.line {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: model.companion.isLineImportant ? "iphone.slash" : "iphone")
                    .accessibilityHidden(true)
                Text(line).fixedSize(horizontal: false, vertical: true)
            }
            .font(.words).foregroundStyle(model.companion.isLineImportant ? .ink : .soft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("other-device")
        }
        if let problem = model.healthProblem {
            Text(problem).font(.words).foregroundStyle(.care).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Questions

    @ViewBuilder private func ask(_ question: Question) -> some View {
        switch question {
        case .tiny:
            QuestionView(question: .tooShort) {
                Button("Keep hiking") {
                    self.question = nil
                    model.goOn()
                }
                .buttonStyle(.main)
                // That nothing is saved is said above.
                Button("End") {
                    self.question = nil
                    model.discard()
                }
                .buttonStyle(OutlineButton(color: .stop)).accessibilityLabel("End hike")
            }
        case .end:
            let isOver = asksToEnd && session.guidance.now != .driving
            QuestionView(question: .end(session.tracker.distance, session.recording.duration(at: now))) {
                Button(isOver ? "Walk on" : "Keep hiking") {
                    self.question = nil
                    if isOver { session.walkOn() }
                }
                .buttonStyle(.main)
                Button("End and save") {
                    self.question = nil
                    if session.isTiny {
                        model.pause()
                        self.question = .tiny
                    } else {
                        model.end()
                    }
                }
                .buttonStyle(.outline)
            }
        }
    }
}

/// Tells its content whether the display is dimmed.
struct Dimmable<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        #if DEBUG
            // A simulator can't dim, so a UI test asks for the look of it.
            let isDimmed = isDimmed || UserDefaults.standard.bool(forKey: "dimmed")
            content(isDimmed).environment(\.isLuminanceReduced, isDimmed)
        #else
            content(isDimmed)
        #endif
    }
}

/// Right after the hike.
private struct SavedView: View {
    let session: HikeSession
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen
    /// What the way went up, m, where the heights of the trail are known.
    @State private var climb: Double?
    @State private var ground: MapGround?

    var body: some View {
        let recording = session.recording
        let time = Units.span(recording.duration(at: 0))
        ZStack {
            ScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        VStack(spacing: 1) {
                            Text(Units.long(recording.distance ?? 0)).font(.now).tightLines()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            // Hardly anything is no climb to speak of.
                            Text(
                                [time, climb.flatMap { $0 < Climb.hardlyAny ? nil : "\(Units.height($0)) up" }]
                                    .compactMap(\.self)
                                    .joined(separator: " · ")
                            )
                            .font(.line).tightLines().monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .background { WordsGround().padding(.horizontal, -15).padding(.bottom, -100) }
                        Button("Done") { model.close() }.buttonStyle(.main).handGestureShortcut(.primaryAction)
                            .padding(.top, 6)
                    }
                    .padding(.horizontal, 15).padding(.bottom, 17).padding(.top, screen.clock.maxY + 6)
                    .frame(minHeight: screen.height)
                    .background { map }
                    Text(recording.hikeName).font(.heading)
                    Text("It goes to your iPhone once that is near.")
                        .font(.words).foregroundStyle(.soft).padding(.horizontal, 18)
                    if let problem = model.healthProblem {
                        Text(problem).font(.words).foregroundStyle(.care).padding(.horizontal, 18)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink)
                .padding(.bottom, 30)
            }
            .ignoresSafeArea()
            // What scrolls doesn't run through the words next to the clock.
            ClockGround()
            RingView(shown: .walk(WalkLine(here: 1), .onward), isHere: false).equatable()
            HStack(spacing: 4) {
                Sign.tick.image.frame(width: 15, height: 15).accessibilityHidden(true)
                Text("Saved").font(.own(.bold, screen.between(13, 14.5))).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("saved")
            }
            .dynamicTypeSize(.large).foregroundStyle(.go).frame(height: 20)
            .padding(.leading, screen.side(ringed: true)).padding(.top, screen.clock.midY - 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: screen.width, height: screen.height)
        .task {
            ground = MapGround(session.shown(withTrails: false), from: session.tracker.start)
            climb = await session.climbed()
        }
    }

    @ViewBuilder private var map: some View {
        if let ground {
            DrawnMap(
                ground: ground, walked: session.tracker.path, start: session.tracker.start,
                margin: EdgeInsets(
                    top: screen.clock.maxY + 10, leading: 28, bottom: screen.height * 0.48, trailing: 28), isOver: true
            )
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.7), location: 0), .init(color: .clear, location: 0.25),
                    ], startPoint: .top, endPoint: .bottom)
            }
            .accessibilityElement().accessibilityLabel("Map of where you walked")
        }
    }
}
