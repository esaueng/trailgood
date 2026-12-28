import SwiftUI
import TrailKit

/// The screen during a hike, and what was saved once it is over.
struct FollowView: View {
    let session: HikeSession
    let edition: Edition
    /// The hiker has seen what was saved.
    let onDone: () -> Void

    var body: some View {
        if session.isSaved {
            JustSavedView(recording: session.recording, edition: edition, onDone: onDone)
        } else {
            TrailView(session: session, edition: edition)
        }
    }
}

/// The band, the map, three numbers and two buttons.
private struct TrailView: View {
    @Bindable var session: HikeSession
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.openURL) private var openURL
    @State private var shown = HikeMapView.Shown.me
    @State private var asksIfTiny = false

    var body: some View {
        let isPaused = session.recording.isPaused
        let text =
            session.issue.flatMap { isPaused ? nil : BandText($0) } ?? BandText(session.guidance, session.estimate)
        GeometryReader { space in
            VStack(spacing: 0) {
                if textSize.isAccessibilitySize {
                    // The words need the room, so the map moves below them.
                    ScrollView {
                        VStack(spacing: 0) {
                            band(text, space)
                            map.frame(height: space.size.height * 0.45)
                            figures
                            oldClosures
                        }
                        .background(.paper)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    band(text, space)
                    map
                    figures
                    oldClosures
                }
                dock(isPaused: isPaused)
            }
        }
        .background {
            VStack(spacing: 0) {
                text.tone.ground
                Color.paper
            }
            .ignoresSafeArea()
        }
        .onChange(of: text.title) {
            AccessibilityNotification.Announcement("\(text.title). \(text.line ?? "")").post()
        }
        .onChange(of: phase, initial: true) {
            session.watch(phase == .active)
            if phase != .active { session.flush() }
        }
        .onDisappear { session.watch(false) }
        .sheet(
            isPresented: Binding {
                session.farAway != nil
            } set: {
                if !$0 { session.farAway = nil }
            }
        ) { farSheet }
        .sheet(isPresented: $asksIfTiny) { tinySheet }
        .interactiveDismissDisabled()
    }

    // MARK: The band

    private func band(_ text: BandText, _ space: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            Band(text: text, isSmall: space.size.height < 640)
            ForEach([session.saveProblem, session.routeProblem].compactMap(\.self), id: \.self) { problem in
                Text(problem).fontWeight(.semibold).foregroundStyle(.care)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.careGround)
            }
        }
    }

    // MARK: The map

    private var map: some View {
        let tracker = session.tracker
        let guidance = session.guidance
        return HikeMapView(
            hike: session.hike, ground: model.maps.ground(for: model.sessionRegions, in: edition), walked: tracker.path,
            me: tracker.lastFix.map { HikeMapView.Me(place: $0.coordinate, facing: session.facing) },
            back: guidance.showsWayBack ? guidance.wayBack?.line ?? [] : [], ahead: session.ahead, isOnTrail: true,
            shown: $shown,
            insets: .zero
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(session.hike.lines(.closed).isEmpty ? "" : "A part of the trail is closed. ")Map of the trail and where you are"
        )
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .overlay(alignment: .topTrailing) {
            if tracker.lastFix != nil {
                Button(shown == .me ? "Whole map" : "Follow me") { shown = shown == .me ? .whole : .me }
                    .buttonStyle(OnMapButton())
                    .padding(12)
            }
        }
    }

    // MARK: Numbers

    private var figures: some View {
        let columns = textSize.isAccessibilitySize ? 1 : 3
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: columns),
            alignment: .leading, spacing: 12
        ) {
            if case .onRoute(let place) = session.guidance.now { figuresAlong(place) } else { figuresOfHike }
        }
        .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 2)
        .background(.paper)
    }

    @ViewBuilder private var figuresOfHike: some View {
        figure(Units.long(session.tracker.distance), "hiked")
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let time = session.recording.duration(at: context.date.timeIntervalSince1970)
            figure(
                Units.time(time), "time",
                read: Duration.seconds(time).formatted(.units(allowed: [.hours, .minutes], width: .wide)))
        }
        let back = session.guidance.wayBack
        figure(back.map { Units.short($0.length) } ?? "–", "back", read: back == nil ? "Not known" : nil)
    }

    /// Under the numbers, so that it takes nothing from what is happening now. It stays there, and says nothing by itself.
    @ViewBuilder private var oldClosures: some View {
        if let text = session.hike.oldClosures() {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                MarkSign(mark: "!", color: .care)
                Text(text).font(.subheadline).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("old-closures")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 10)
            .background(.paper)
        }
    }

    /// How far it still is on a walk, and about when it is done.
    @ViewBuilder private func figuresAlong(_ place: HikeTracker.Place) -> some View {
        let estimate = session.estimate
        let hours = estimate.map { $0.time / 3600 }
        figure(Units.short(place.left), "left")
        figure(
            hours.map { Units.duration(hours: $0, brief: true) } ?? "–",
            place.isClimbKnown ? "to go, about" : "to go, about, on level ground",
            read: hours.map { Units.duration(hours: $0) } ?? "Not known")
        figure(
            estimate.map { Units.clock($0.finish) } ?? "–", "finish, about", read: estimate == nil ? "Not known" : nil)
    }

    private func figure(_ value: String, _ name: String, read: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.figure).monospacedDigit().foregroundStyle(.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel(read ?? value)
            Text(name).font(.subheadline).foregroundStyle(.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Buttons

    private func dock(isPaused: Bool) -> some View {
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if isPaused {
                Button("Keep hiking") { session.goOn() }.buttonStyle(.main)
                endButton.buttonStyle(.outline)
            } else if session.issue != nil {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .buttonStyle(.main)
                pauseButton
            } else {
                switch session.guidance.now {
                case .back, .routeEnd:
                    endButton.buttonStyle(.main)
                    Button("Walk on") { session.walkOn() }.buttonStyle(.outline)
                case .driving:
                    endButton.buttonStyle(.main)
                default:
                    if session.wantsWayBack, session.guidance.wayBack != nil {
                        Button("Keep hiking") { session.lead(back: false) }.buttonStyle(.main)
                    } else if session.guidance.offersWayBack {
                        Button("Way back") { session.lead(back: true) }.buttonStyle(.main)
                    }
                    pauseButton
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(.paper)
    }

    private var pauseButton: some View {
        Button("Pause or end") { session.pause() }.buttonStyle(.outline)
    }

    private var endButton: some View {
        Button("End hike") {
            if session.isTiny { asksIfTiny = true } else { session.end() }
        }
    }

    // MARK: Questions

    private var farSheet: some View {
        AskSheet(
            title: "You’re \(session.farAway.map(Units.far) ?? "too far") away",
            texts: ["Start the hike when you get there. Nothing is saved of this one."]
        ) {
            Button("Stop this hike") {
                session.farAway = nil
                model.discard(session)
            }
            .buttonStyle(.main)
            Button("Keep hiking") { session.farAway = nil }.buttonStyle(.quiet)
        }
    }

    private var tinySheet: some View {
        AskSheet(
            title: "You’ve hardly left",
            texts: ["\(Units.short(session.tracker.distance)) so far. Too little to save."]
        ) {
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

/// What is happening now, to be read at a glance.
private struct Band: View {
    let text: BandText
    let isSmall: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        let layout =
            isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
        let size = isSmall ? 66.0 : 84
        layout {
            if let sign = text.sign {
                sign.image.frame(width: size, height: size).rotationEffect(.degrees(text.turn))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(text.title).font(.now).accessibilityAddTraits(.isHeader).accessibilityIdentifier("status")
                    .fixedSize(horizontal: false, vertical: true)
                if let line = text.line {
                    Text(line).font(.line).accessibilityIdentifier("status-line")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // A direction must never be cut short, and each text needs to be told so itself.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: isSmall ? 104 : 128, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, isSmall ? 10 : 12)
        .foregroundStyle(text.tone.words)
        .background(text.tone.ground)
    }
}

extension BandText.Tone {
    /// The same in light and dark.
    fileprivate var ground: Color {
        switch self {
        case .green: Color(uiColor: UIColor(hex: 0x0F5233))
        case .amber: Color(uiColor: UIColor(hex: 0xFFC12E))
        case .red: Color(uiColor: UIColor(hex: 0x941210))
        case .ink: Color(uiColor: UIColor(hex: 0x0F2226))
        }
    }

    fileprivate var words: Color { self == .amber ? Color(uiColor: UIColor(hex: 0x0F2226)) : .white }
}
