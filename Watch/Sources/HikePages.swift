import SwiftUI
import TrailKit

/// The watch during a hike, and what was saved once it is over.
struct HikePages: View {
    let session: HikeSession
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var page = Page.face
    @State private var question: Question?
    @State private var ground: MapGround

    enum Page { case buttons, face, map }
    private enum Question: Identifiable {
        case end, tiny
        var id: Self { self }
    }

    init(session: HikeSession) {
        self.session = session
        _ground = State(initialValue: MapGround(session.hike))
    }

    var body: some View {
        if session.isSaved {
            SavedView(session: session, ground: ground)
        } else {
            pages
        }
    }

    private var pages: some View {
        let isPaused = session.recording.isPaused
        let text =
            session.issue.flatMap { isPaused ? nil : WristText($0) }
            ?? WristText(session.guidance, session.estimate, facing: session.facing)
        return Dimmable { isDimmed in
            if isDimmed {
                // The map would have to be drawn all the time, and says less at a glance.
                TabView {
                    TrailFace(text: text, problems: model.problems) {}
                        .accessibilityElement().accessibilityLabel(text.spoken).accessibilityIdentifier("face")
                }
                .tabViewStyle(.verticalPage)
            } else {
                TabView(selection: $page) {
                    if !isPaused { buttons.tag(Page.buttons) }
                    face(text, isPaused: isPaused).tag(Page.face)
                    map.tag(Page.map)
                }
                .tabViewStyle(.verticalPage)
            }
        }
        .onChange(of: text.title) { if !isPaused { AccessibilityNotification.Announcement(text.spoken).post() } }
        // The next thing to know is on the face.
        .onChange(of: isPaused) { page = .face }
        .onChange(of: phase, initial: true) {
            session.watch(phase == .active)
            if phase == .active { return }
            session.flush()
            page = .face
        }
        .onDisappear { session.watch(false) }
        // Without a trail the map is of what is around the hiker.
        .onChange(of: session.hike.hasNoTrail ? session.around?.middle ?? session.tracker.start : nil, initial: true) {
            if let place = $1 { ground = MapGround(session.shown(withTrails: true), from: place) }
        }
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

    // MARK: The face

    private func face(_ text: WristText, isPaused: Bool) -> some View {
        TrailFace(text: text, problems: model.problems) {
            if isPaused {
                Button("Keep hiking") { model.goOn() }.buttonStyle(MainButton()).handGestureShortcut(.primaryAction)
                Button("End hike") { if session.isTiny { question = .tiny } else { model.end() } }
                    .buttonStyle(.outline)
            } else if asksToEnd {
                // The second tap is in the question.
                Button("End hike") { question = .end }
                    .buttonStyle(MainButton(color: .white, words: text.tone.ground))
                    .handGestureShortcut(.primaryAction)
            }
        }
        .disabled(model.companion.isWaiting)
        .contentShape(.rect)
        .onTapGesture { if !isPaused, !asksToEnd { page = .map } }
        .background {
            // For the double tap, which the main button on another page would not get.
            if !isPaused, !asksToEnd, let main {
                Button(main.name, action: main.action)
                    .handGestureShortcut(.primaryAction)
                    .buttonStyle(.plain).foregroundStyle(.clear).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: isPaused || asksToEnd ? .contain : .ignore)
        .accessibilityLabel(text.spoken)
        .accessibilityIdentifier("face")
        .accessibilityAction(named: "Map") { page = .map }
        .accessibilityActions {
            if let main { Button(main.name, action: main.action) }
        }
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

    // MARK: Buttons

    private var buttons: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let main {
                    Button(main.name) {
                        main.action()
                        page = .face
                    }
                    .buttonStyle(.main)
                }
                Button("Pause or end") { model.pause() }.buttonStyle(.outline)
                HStack(alignment: .top) {
                    figure(Units.long(session.tracker.distance), "hiked")
                    figure(Units.time(session.recording.duration(at: Date.now.timeIntervalSince1970)), "time")
                }
                .padding(.top, 4)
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
            .padding(.horizontal, 4)
            .disabled(model.companion.isWaiting)
        }
        .containerBackground(.black, for: .tabView)
    }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.now).monospacedDigit().foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(name).font(.words).foregroundStyle(.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: The map

    @State private var isWhole = false

    @ViewBuilder private var map: some View {
        let guidance = session.guidance
        let tracker = session.tracker
        Group {
            // Drawn only while it is looked at.
            if page == .map {
                DrawnMap(
                    ground: ground, walked: tracker.path,
                    back: guidance.showsWayBack ? guidance.wayBack?.line ?? [] : [], ahead: session.ahead,
                    me: tracker.lastFix.map { DrawnMap.Me(place: $0.coordinate, facing: session.facing) },
                    isWhole: isWhole || tracker.lastFix == nil)
            } else {
                Color(hex: Shade.land.dark)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel(
            session.hike.hasNoTrail
                ? "Map of where you have walked and where you are"
                : "\(session.hike.lines(.closed).isEmpty ? "" : "A part of the trail is closed. ")Map of the trail and where you are"
        )
        .accessibilityIdentifier("map")
        .overlay(alignment: .bottom) {
            if tracker.lastFix != nil {
                Button(isWhole ? "Follow me" : "Whole map") { isWhole.toggle() }
                    .font(.heading).foregroundStyle(.ink)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Color(hex: Shade.paper.dark), in: .capsule)
            }
        }
    }

    // MARK: Questions

    @ViewBuilder private func ask(_ question: Question) -> some View {
        switch question {
        case .tiny:
            QuestionView(question: .hardlyLeft(session.tracker.distance)) {
                Button("Keep hiking") {
                    self.question = nil
                    model.goOn()
                }
                .buttonStyle(.main)
                Button("Stop without saving") {
                    self.question = nil
                    model.discard()
                }
                .buttonStyle(OutlineButton(color: .stop))
            }
        case .end:
            let isDriving = session.guidance.now == .driving
            QuestionView(question: StartQuestion(title: "End this hike?", texts: [])) {
                Button("End hike") {
                    self.question = nil
                    if session.isTiny {
                        model.pause()
                        self.question = .tiny
                    } else {
                        model.end()
                    }
                }
                .buttonStyle(.main)
                Button(isDriving ? "Keep hiking" : "Walk on") {
                    self.question = nil
                    if !isDriving { session.walkOn() }
                }
                .buttonStyle(.outline)
            }
        }
    }
}

/// Tells its content whether the display is dimmed.
private struct Dimmable<Content: View>: View {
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
    let ground: MapGround
    @Environment(WatchModel.self) private var model

    var body: some View {
        let recording = session.recording
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Saved").font(.now).accessibilityAddTraits(.isHeader).accessibilityIdentifier("saved")
                Text(recording.hikeName).font(.heading)
                Text("\(Units.long(recording.distance ?? 0)) in \(Units.time(recording.duration(at: 0)))")
                    .font(.line).monospacedDigit()
                DrawnMap(ground: ground, walked: session.tracker.path, isOver: true)
                    .frame(height: 110).clipShape(.rect(cornerRadius: 22))
                    .accessibilityElement().accessibilityLabel("Map of where you walked")
                Text("It goes to Hikes on your iPhone by itself, once that is near.")
                    .font(.words).foregroundStyle(.soft)
                if let problem = model.healthProblem { Text(problem).font(.words).foregroundStyle(.care) }
                Button("Done") { model.close() }.buttonStyle(.main).handGestureShortcut(.primaryAction)
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }
}
