import SwiftUI
import TrailKit

/// The three hike screens side by side, small and alive. One is picked like a watch face: swipe or turn the crown, then tap.
///
/// The same at the first opening, during a hike and from the list of trails.
struct HikeScreenPicker: View {
    /// What all three show: the hike as it is right now, or `SamplePicker`.
    let face: HikeFace
    /// The one that is used now. Nil when nobody has picked any yet. At the first opening it can still come from the iPhone.
    let chosen: HikeScreen?
    /// The hiker has never seen it: it says how it is used, and there is nothing to go back to.
    var isFirst = false
    /// How long the picked one stays, large, before what comes next. No time where the same hike comes next.
    var stay = Duration.zero
    /// It is on the screen, or nothing had to grow.
    let done: () -> Void

    /// The one in the middle.
    @State private var middle: HikeScreen
    /// The hiker has moved the row. From then on nothing else does.
    @State private var isMoved = false
    /// The place of the one in the middle, for the crown.
    @State private var crown: Double
    @FocusState private var hasCrown: Bool
    /// The one that was tapped, and whether it has the whole screen by now.
    @State private var picked: HikeScreen?
    @State private var isLarge = false
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        face: HikeFace, chosen: HikeScreen?, isFirst: Bool = false, stay: Duration = .zero, done: @escaping () -> Void
    ) {
        (self.face, self.chosen, self.isFirst, self.stay, self.done) = (face, chosen, isFirst, stay, done)
        let first = chosen ?? .ring
        _middle = State(initialValue: first)
        _crown = State(initialValue: Double(Self.place(of: first)) * Self.turn)
    }

    /// So much of the crown for each: a small turn only goes to the next one.
    private static let turn = 2.0
    private static func place(of look: HikeScreen) -> Int { HikeScreen.allCases.firstIndex(of: look) ?? 0 }

    /// The words under it have room between them and the dots, also when they are large.
    private var scale: Double { screen.between(0.55, 0.56) }
    private var top: Double { screen.clock.maxY + 3 }
    private static let gap = 9.0
    private static let growing = 0.35

    var body: some View {
        ZStack {
            Color.black
            ZStack {
                gallery
                PageTitle(name: "Hike screen").allowsHitTesting(false)
                caption
            }
            .opacity(picked == nil ? 1 : 0)
            .animation(.smooth(duration: 0.2), value: picked)
            if let picked { large(picked) }
        }
        .frame(width: screen.width, height: screen.height)
        .sensoryFeedback(.selection, trigger: middle)
        .onChange(of: chosen) { if let look = Self.goes(to: chosen, isMoved: isMoved || picked != nil) { show(look) } }
        // At the first opening there is nothing to go back to.
        .accessibilityAction(.escape) { if !isFirst { done() } }
    }

    // MARK: Side by side

    private var gallery: some View {
        let step = screen.width * scale + Self.gap
        // All three are there for VoiceOver, also the one that is out of sight.
        let row = HStack(spacing: Self.gap) {
            ForEach(HikeScreen.allCases) { look in
                let isInSight = abs(Self.place(of: look) - Self.place(of: middle)) <= 1
                Button {
                    if look == middle { pick(look) } else { bring(look) }
                } label: {
                    SmallLook(look: look, face: face, scale: scale, isInSight: isInSight).equatable()
                }
                .buttonStyle(.plain)
                // A little smaller and darker, the further it is from the middle.
                .visualEffect { [width = screen.width] content, space in
                    let away = min(abs(space.frame(in: .named(Self.space)).midX - width / 2) / step, 1)
                    return content.scaleEffect(1 - away * 0.1).opacity(1 - away * 0.45)
                }
                .accessibilityElement()
                .accessibilityLabel(look.name)
                .accessibilityAddTraits(look == chosen ? [.isButton, .isSelected] : .isButton)
                // Who can't see which one is in the middle needs only one tap.
                .accessibilityAction { pick(look) }
                .accessibilityIdentifier("look-\(look.rawValue)")
            }
        }
        // What ignores the safe area in the looks would else move out of them. The row itself moves by `Sliding`.
        return ScrollView(.horizontal) {
            row.modifier(
                Sliding(
                    step: step, start: CGPoint(x: screen.width * (1 - scale) / 2, y: top), size: screen.size,
                    place: Self.place(of: middle), count: HikeScreen.allCases.count, begins: { isMoved = true }
                ) {
                    if HikeScreen.allCases.indices.contains($0) { bring(HikeScreen.allCases[$0]) }
                })
        }
        .scrollDisabled(true).scrollIndicators(.never)
        .contentMargins(0, for: .scrollContent)
        .coordinateSpace(.named(Self.space))
        .ignoresSafeArea()
        .focusable().focused($hasCrown)
        .digitalCrownRotation(
            $crown, from: 0, through: Double(HikeScreen.allCases.count - 1) * Self.turn, by: 1, sensitivity: .low,
            // The tick is that of the one in the middle, for a swipe too.
            isContinuous: false, isHapticFeedbackEnabled: false
        )
        .digitalCrownAccessory(.hidden)
        .onChange(of: Int((crown / Self.turn).rounded())) { _, next in
            if HikeScreen.allCases.indices.contains(next) { bring(HikeScreen.allCases[next]) }
        }
        .onChange(of: middle) {
            // Not while the crown is what moves it.
            let place = Self.place(of: middle)
            if Int((crown / Self.turn).rounded()) != place { crown = Double(place) * Self.turn }
        }
        .onAppear { hasCrown = true }
        .disabled(picked != nil)
    }

    private nonisolated static let space = "gallery"

    private var caption: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                if middle == chosen { Sign.tick.image.frame(width: 17, height: 17).foregroundStyle(.go) }
                Text(middle.name).font(.own(.heavy, screen.between(17, 20))).lineHeight(.tight).foregroundStyle(.ink)
            }
            if isFirst {
                Text("Swipe, then tap one").font(.system(size: screen.between(12.5, 15)))
                    .foregroundStyle(.soft).padding(.top, 1)
            }
            Spacer(minLength: 0)
            PageDots(count: HikeScreen.allCases.count, current: Self.place(of: middle), axis: .horizontal)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 14)
        .padding(.top, top + screen.height * scale + 4)
        .padding(.bottom, screen.between(8, 10))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        // The names are on the three.
        .accessibilityLabel("Swipe, then tap one")
        .accessibilityHidden(!isFirst)
    }

    /// Where a choice that has just come from the iPhone moves the row. Nowhere once the hiker has moved it.
    static func goes(to chosen: HikeScreen?, isMoved: Bool) -> HikeScreen? { isMoved ? nil : chosen }

    /// The hiker moves the row.
    private func bring(_ look: HikeScreen) {
        guard look != middle else { return }
        isMoved = true
        show(look)
    }

    private func show(_ look: HikeScreen) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { middle = look }
    }

    // MARK: The one that is picked

    private func pick(_ look: HikeScreen) {
        guard picked == nil else { return }
        HikeScreen.choice.pick(look)
        if reduceMotion { return done() }
        middle = look
        picked = look
    }

    /// It grows from where it was to the whole screen, as a watch face does.
    private func large(_ look: HikeScreen) -> some View {
        let small = scale
        return HikeLook(look: look, face: face)
            .dynamicTypeSize(.large)
            .clipShape(.rect(cornerRadius: screen.corner))
            .scaleEffect(isLarge ? 1 : small)
            .offset(y: isLarge ? 0 : top + screen.height * small / 2 - screen.height / 2)
            .allowsHitTesting(false).accessibilityHidden(true)
            // Gone with the picker, such as when a hike or a warning comes first.
            .task {
                withAnimation(.smooth(duration: Self.growing)) { isLarge = true }
                try? await Task.sleep(for: .seconds(Self.growing) + stay)
                if !Task.isCancelled { done() }
            }
    }
}

/// The row follows the finger, and stops at the next one: never past one that wasn't in the middle. The looks aren't drawn again
/// for that, only moved.
private struct Sliding: ViewModifier {
    let step: Double
    /// Where the first one is, and how large the screen is. A swipe can begin anywhere on that.
    let start: CGPoint
    let size: CGSize
    /// Of the one in the middle.
    let place: Int
    let count: Int
    /// The finger moves it.
    let begins: () -> Void
    let go: (Int) -> Void
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.3))) private var pull = 0.0

    func body(content: Content) -> some View {
        content
            .offset(x: start.x + pull - Double(place) * step, y: start.y)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(.rect)
            // Before the buttons, so that a swipe that begins on one doesn't tap it.
            .highPriorityGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in
                        let way = min(max(drag.translation.width, -step), step)
                        let hasNext = way < 0 ? place < count - 1 : place > 0
                        pull = hasNext ? way : way / 4
                    }
                    // Straight up or down it stays where it is.
                    .onChanged { if abs($0.translation.width) > abs($0.translation.height) { begins() } }
                    .onEnded { drag in
                        let way = drag.predictedEndTranslation.width
                        if abs(way) > step / 3 { go(place + (way < 0 ? 1 : -1)) }
                    })
    }
}

/// One of the three, as large as it is in the picker.
struct SmallLook: View, Equatable {
    let look: HikeScreen
    let face: HikeFace
    let scale: Double
    /// Only what can be seen is drawn again.
    let isInSight: Bool
    var time = Date.now
    @Environment(\.screen) private var screen

    static nonisolated func == (a: SmallLook, b: SmallLook) -> Bool {
        MainActor.assumeIsolated { a.look == b.look && a.scale == b.scale && !a.isInSight && !b.isInSight }
    }

    var body: some View {
        HikeLook(look: look, face: face)
            .overlay { clock }
            .clipShape(.rect(cornerRadius: screen.corner))
            .overlay {
                RoundedRectangle(cornerRadius: screen.corner).stroke(Color(hex: 0x54666B), lineWidth: 1.5 / scale)
            }
            // Smaller by itself than any text size.
            .dynamicTypeSize(.large)
            .scaleEffect(scale)
            .frame(width: screen.width * scale, height: screen.height * scale)
            .contentShape(.rect(cornerRadius: screen.corner * scale))
    }

    /// Where watchOS draws the time on the large one.
    private var clock: some View {
        Text(time.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
            .font(.system(size: screen.between(15, 17), weight: .medium)).monospacedDigit()
            .foregroundStyle(face.isDimmed ? Color(hex: 0x9FB0B2) : .white)
            .lineLimit(1).fixedSize()
            .position(x: screen.clock.midX, y: screen.clock.midY)
    }
}

// MARK: Without a hike

/// The picker before anybody hikes, with a made-up walk that goes on slowly.
struct SamplePicker: View {
    let chosen: HikeScreen?
    var isFirst = false
    let done: () -> Void
    @State private var sample: SampleFace?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WholeScreen {
            Dimmable { isDimmed in
                if let sample {
                    HikeScreenPicker(
                        face: sample.face(isDimmed: isDimmed), chosen: chosen, isFirst: isFirst,
                        stay: .milliseconds(500), done: done
                    )
                    .task(id: phase == .active && !isDimmed && !reduceMotion) {
                        guard phase == .active, !isDimmed, !reduceMotion else { return }
                        while (try? await Task.sleep(for: SampleFace.every)) != nil { sample.goOn() }
                    }
                }
            }
        }
        .task {
            guard sample == nil else { return }
            if let walk = await SampleFace.walk() { sample = SampleFace(walk) } else { done() }
        }
    }
}

/// What the hike screens show of `SampleWalk`.
@MainActor @Observable
final class SampleFace {
    static let every = Duration.milliseconds(500)
    /// m. Some six times as fast as people walk, so that it is seen.
    private static let step = 4.0

    private var walk: SampleWalk
    /// The walk begins there again, long after anyone has picked one.
    @ObservationIgnored private let first: SampleWalk
    @ObservationIgnored private let ground: MapGround
    @ObservationIgnored private let hill: HillShape

    init(_ walk: SampleWalk) {
        (first, self.walk) = (walk, walk)
        ground = MapGround(walk.hike)
        hill = HillShape(walk.profile)
    }

    /// Not on the main thread, as the hiker has walked a third of it by then.
    @concurrent static func walk() async -> SampleWalk? { SampleWalk() }

    func goOn() { if walk.isOver { walk = first } else { walk.walk(Self.step) } }

    func face(isDimmed: Bool) -> HikeFace {
        let (guidance, estimate) = (walk.guidance, walk.estimate)
        let text = WristText(guidance, estimate, facing: walk.facing)
        var map = HikeMap(ground: ground, walked: walk.tracker.path, ahead: walk.tracker.ahead)
        map.me = walk.tracker.lastFix.map { DrawnMap.Me(place: $0.coordinate, facing: walk.facing) }
        var face = HikeFace(words: HikeWords(text, guidance, estimate), map: map)
        (face.line, face.hill, face.isDimmed) = (walk.line, hill, isDimmed)
        return face
    }
}
