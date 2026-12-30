import SwiftUI
import TrailKit

/// What is wrong, on every page but the hike screen: under the clock, always in the same place, with the same letters for all
/// of it.
struct PageWarning: View {
    /// Nil while nothing is wrong. That something is closed is said all the same.
    private let words: HikeWords?
    private let closed: String?
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    init(words: HikeWords) { (self.words, closed) = (words, words.closedInShort) }

    /// Nil when there is nothing to say.
    init?(_ words: HikeWords, isWrong: Bool) {
        guard isWrong || words.closedInShort != nil else { return nil }
        (self.words, closed) = (isWrong ? words : nil, words.closedInShort)
    }

    private var title: String? { words.flatMap { $0.header ?? $0.title } }
    private var lines: [String] { [title, closed].compactMap(\.self) }

    /// The size of the letters, the largest at which each of the lines has room next to its sign.
    static func letters(for lines: [String], on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        let most = textSize.isAccessibilitySize ? screen.between(17, 20) : screen.between(14, 16)
        let font = UIFont(name: "NationalPark-Bold", size: most) ?? .boldSystemFont(ofSize: most)
        let wide = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        // The sign is as large as the letters.
        let room = screen.width - screen.side(ringed: false) - after - gap
        return (min(most, most * room / (wide + most)) * 2).rounded(.down) / 2
    }
    private static let gap = 4.0
    private static let after = 9.0

    private static func high(_ letters: Double) -> Double { (letters * 1.2).rounded(.up) + 2 }

    /// How much lower the page begins.
    func height(on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        Double(lines.count) * Self.high(Self.letters(for: lines, on: screen, textSize)) + 1
    }

    var body: some View {
        let letters = Self.letters(for: lines, on: screen, textSize)
        VStack(alignment: .leading, spacing: 0) {
            if let words, let title {
                line(title, words.text.sign, turn: words.text.turn, letters).foregroundStyle(words.color)
            }
            if let closed { line(closed, .closed, letters).foregroundStyle(.stop) }
        }
        .dynamicTypeSize(.large)
        .padding(.leading, screen.side(ringed: false)).padding(.trailing, Self.after)
        .padding(.top, screen.clock.maxY + 1)
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .ignoresSafeArea().allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words?.spoken ?? closed.map(Units.spoken) ?? "")
        .accessibilityIdentifier(words == nil ? "closed-part" : "warning")
    }

    private func line(_ text: String, _ sign: Sign?, turn: Double = 0, _ letters: Double) -> some View {
        HStack(spacing: Self.gap) {
            if let sign {
                sign.image.scaledToFit().frame(width: letters, height: letters).rotationEffect(.degrees(turn))
            }
            Text(text).font(.own(.bold, letters)).lineLimit(1).fixedSize()
        }
        .frame(height: Self.high(letters))
    }
}

/// The name of a page next to the clock, and what is wrong under it.
private struct PageTitle: View {
    let name: String
    let warning: PageWarning?
    @Environment(\.screen) private var screen

    var body: some View {
        if let warning { warning }
        Text(name).font(.own(.bold, screen.between(15, 17))).foregroundStyle(.ink).dynamicTypeSize(.large)
            .frame(height: 20)
            .padding(.leading, screen.side(ringed: false)).padding(.top, screen.clock.midY - 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityHidden(true)
    }
}

/// "Way back", "Pause" and "End". All of them are in sight at once whatever the text size, always in the same places, and with
/// letters of one size.
struct HikeButtons: View {
    struct Main {
        let name: String
        let symbol: String
        let action: () -> Void
    }
    /// Nil when there is no way back to ask for.
    var main: Main?
    /// All there is for them.
    let height: Double
    let pause: () -> Void
    let end: () -> Void
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    /// How much larger than usual the words and the signs over them are.
    struct Look: Hashable {
        var words: Double
        /// Where there is no room for a sign the word is enough.
        var sign: Double?

        /// The first that fits is taken. Large letters are worth more than a sign.
        static func all(for textSize: DynamicTypeSize) -> [Look] {
            let usual = [Look(words: 1, sign: 1), Look(words: 1, sign: 0.8), Look(words: 1, sign: 0.6), least]
            guard textSize >= .xxLarge else { return usual }
            let large = textSize.isAccessibilitySize ? [1.4, 1.3, 1.2, 1.1] : [1.2, 1.1]
            return large.flatMap { [Look(words: $0, sign: 1), Look(words: $0, sign: 0.7)] }
                + large.map { Look(words: $0) } + usual
        }
        static let least = Look(words: 1)
    }

    var body: some View {
        ViewThatFits(in: [.horizontal, .vertical]) {
            ForEach(Look.all(for: textSize), id: \.self) { look in
                Tiles(main: main, look: look, height: height, pause: pause, end: end)
            }
        }
        .frame(width: screen.width - 20, height: height)
        // They have been made as large as they can be.
        .dynamicTypeSize(.large)
    }

    /// As large as it is told, and larger where a word needs that.
    struct Tiles: View {
        let main: Main?
        let look: Look
        let height: Double
        let pause: () -> Void
        let end: () -> Void
        @Environment(\.screen) private var screen

        private static let gap = 6.0

        var body: some View {
            let wide = screen.width - 20
            // Two of them lie over each other, as wide as the screen.
            let low =
                main == nil ? (height - Self.gap) / 2 : min(max(50, (height * 0.44).rounded()), (height - Self.gap) / 2)
            let half = main == nil ? wide : (wide - Self.gap) / 2
            let row =
                main == nil ? AnyLayout(VStackLayout(spacing: Self.gap)) : AnyLayout(HStackLayout(spacing: Self.gap))
            VStack(spacing: Self.gap) {
                if let main {
                    Button(action: main.action) {
                        label(main.name, main.symbol, isMain: true, wide, height - Self.gap - low)
                    }
                    .buttonStyle(Tile(isMain: true))
                }
                row {
                    Button(action: pause) { label("Pause", "pause.fill", half, low) }
                    Button(action: end) { label("End", "stop.fill", half, low) }
                }
                .buttonStyle(Tile())
            }
        }

        private func label(
            _ name: String, _ symbol: String, isMain: Bool = false, _ width: Double, _ height: Double
        ) -> some View {
            VStack(spacing: 2) {
                if let sign = look.sign {
                    Image(systemName: symbol)
                        .font(
                            .system(
                                size: (isMain ? screen.between(26, 30) : screen.between(21, 24)) * sign, weight: .heavy)
                        )
                        .foregroundStyle(isMain ? .onLake : .lake)
                }
                Text(name).font(.own(.bold, (isMain ? screen.between(20, 23) : screen.between(17, 20)) * look.words))
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .frame(minWidth: width, minHeight: height)
        }
    }

    private struct Tile: ButtonStyle {
        var isMain = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isMain ? .onLake : .ink)
                .background(isMain ? .lake : .mist, in: .rect(cornerRadius: 24))
                .contentShape(.rect(cornerRadius: 24))
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// The heights of the walk, and what there is still to climb.
struct ClimbPage: View {
    let hill: HikeSession.Hill
    let line: WalkLine
    var way = WalkLine.Way.onward
    /// m. Nil when nobody can say it now.
    let left: Double?
    var isHere = true
    var warning: PageWarning?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen
    @Environment(\.isLuminanceReduced) private var isDimmed

    private var number: String { Units.height(left ?? hill.up) }
    private var note: String { left == nil ? "up in all" : "still to climb" }

    var body: some View {
        ZStack {
            PageTitle(name: "Climb", warning: warning)
            VStack(spacing: 0) {
                HillView(
                    hill: hill.shape, line: line, way: way, mood: isDimmed ? .dimmed : isHere ? .bright : .faded,
                    isHere: isHere
                )
                .equatable()
                .frame(maxHeight: screen.height * 0.4)
                Spacer(minLength: 4)
                Text(number).font(.own(.heavy, screen.between(33, 40), like: .title)).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.6).lineHeight(.tight)
                Text(note).font(.own(.semibold, screen.between(14, 15))).lineHeight(.tight)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .foregroundStyle(isDimmed ? Color(hex: 0x9FB0B2) : .ink)
            .padding(.top, screen.clock.maxY + 6 + (warning?.height(on: screen, textSize) ?? 0))
            .padding(.bottom, screen.between(16, 24))
            .accessibilityElement()
            .accessibilityLabel(
                "Climb, \(Units.spoken(number)) \(note)\(line.closed.isEmpty ? "" : ". A part of the trail is closed.")"
            )
            .accessibilityIdentifier("climb")
        }
    }
}

/// How far, how long, how fast, and when it gets dark.
struct NumbersPage: View {
    let session: HikeSession
    var warning: PageWarning?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen
    @Environment(\.isLuminanceReduced) private var isDimmed

    private struct Row: Identifiable {
        let value: String
        let name: String
        var spoken: String?
        var id: String { name }
    }

    private func rows(at now: Date) -> [Row] {
        let seconds = session.recording.duration(at: now.timeIntervalSince1970)
        let pace = session.tracker.currentPace
        var rows = [
            Row(value: Units.long(session.tracker.distance), name: "hiked"),
            Row(
                value: Units.time(seconds), name: "time",
                spoken: Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))),
            Row(
                value: pace.map { Units.pace($0) } ?? "–", name: Units.paceName,
                spoken: pace.map { Units.paceSpoken($0) } ?? "Pace not known"),
        ]
        let place = session.tracker.lastFix?.coordinate ?? session.hike.start
        if let sunset = place.flatMap({ Daylight(on: now, at: $0)?.sunset }) {
            // Nobody takes it for the morning.
            let brief = sunset.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
            rows.append(
                Row(value: brief, name: "sunset", spoken: "Sunset at \(Units.clock(sunset.timeIntervalSince1970))"))
        }
        return rows
    }

    var body: some View {
        ZStack {
            PageTitle(name: "Numbers", warning: warning)
            TimelineView(.periodic(from: Date(timeIntervalSince1970: session.recording.startedAt), by: 20)) { time in
                let rows = rows(at: time.date)
                ViewThatFits(in: .vertical) {
                    ForEach([DynamicTypeSize.accessibility2, .xxLarge, .large, .xSmall], id: \.self) { size in
                        list(rows).dynamicTypeSize(...size)
                    }
                }
            }
            .foregroundStyle(isDimmed ? Color(hex: 0x9FB0B2) : .ink)
            .padding(.top, screen.clock.maxY + 4 + (warning?.height(on: screen, textSize) ?? 0))
            .padding(.bottom, 14)
            .padding(.leading, screen.side(ringed: false) + 2).padding(.trailing, 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("numbers")
    }

    private func list(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(row.value).font(.own(.heavy, screen.between(27, 33), like: .title)).monospacedDigit()
                        .lineHeight(.tight).layoutPriority(1)
                    Text(row.name).font(.own(.semibold, screen.between(14, 15)))
                        .foregroundStyle(isDimmed ? Color(hex: 0x9FB0B2) : .soft)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityElement()
                .accessibilityLabel(
                    row.name == "sunset" || row.name == Units.paceName
                        ? row.spoken ?? row.value : "\(row.spoken ?? Units.spoken(row.value)), \(row.name)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The map as large as the screen, with north up. The crown makes it larger and smaller.
struct BigMap: View {
    let map: HikeMap
    let start: Coordinate?
    let label: String
    /// In the color of what is wrong, if anything.
    var edge: Color?
    let close: () -> Void
    @Environment(\.screen) private var screen
    /// Of all steps, from the whole walk, 0, to the closest look, 1.
    @State private var zoom: Double?
    @FocusState private var isFocused: Bool

    private static let closest = 0.6
    /// Points for each meter, to begin with.
    private static let usual = 0.12
    private var margin: EdgeInsets { EdgeInsets(top: 40, leading: 26, bottom: 30, trailing: 26) }

    /// All of the walk.
    private var least: Double {
        let box = map.ground.hasNoTrail && !map.walked.isEmpty ? map.ground.box(of: map.walked) : map.ground.box
        return min(DrawnMap.scale(of: box, in: screen.size, margin), Self.closest / 2)
    }

    var body: some View {
        let least = least
        let steps = log2(Self.closest / least)
        let now = zoom ?? min(max(log2(Self.usual / least) / steps, 0), 1)
        let scale = least * exp2(now * steps)
        let across = screen.between(28, 32)
        ZStack {
            drawn(now == 0 || map.me == nil ? .whole : .north(scale: scale))
                .accessibilityElement().accessibilityLabel(label).accessibilityIdentifier("map")
                .accessibilityValue(now == 0 ? "Whole map" : "Around you")
                .accessibilityAdjustableAction { zoom = min(max(now + ($0 == .increment ? 0.2 : -0.2), 0), 1) }
                .accessibilityAction(.escape, close)
            LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.26))
                .allowsHitTesting(false)
            if let edge { RingView(shown: .warning(edge)).equatable() }
            bar(now)
            ScaleBar(scale: scale).padding(.leading, screen.between(24, 30)).padding(.bottom, screen.between(14, 18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.lake)
                    .frame(width: across, height: across).background(.mist, in: .circle).padding(8).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the map")
            // All of it is on the screen, though the time is higher on a small watch.
            .position(x: screen.side(ringed: false) + 14, y: max(screen.clock.midY, across / 2 + 4))
        }
        .frame(width: screen.width, height: screen.height)
        .focusable().focused($isFocused)
        .digitalCrownRotation(
            Binding {
                now
            } set: {
                zoom = $0
            }, from: 0, through: 1, by: 0.02, sensitivity: .medium,
            isContinuous: false, isHapticFeedbackEnabled: true
        )
        .digitalCrownAccessory(.hidden)
        .onAppear { isFocused = true }
    }

    private func drawn(_ sight: DrawnMap.Sight) -> DrawnMap {
        var drawn = map.drawn(sight, margin: margin)
        drawn.start = start
        return drawn
    }

    /// How close the map is, next to the crown.
    private func bar(_ zoom: Double) -> some View {
        let high = screen.height * 0.28
        return Capsule().fill(.white.opacity(0.25)).frame(width: 5, height: high)
            .overlay(alignment: .bottom) {
                Capsule().fill(.lake).frame(width: 5, height: 14).offset(y: -zoom * (high - 14))
            }
            .padding(.trailing, edge == nil ? 6 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ScaleBar: View {
    /// Points for each meter.
    let scale: Double

    var body: some View {
        if let long = Units.scales.first(where: { $0.metres * scale >= 30 }) {
            VStack(alignment: .leading, spacing: 2) {
                Path { path in
                    path.addLines([
                        CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 4), CGPoint(x: long.metres * scale - 1, y: 4),
                        CGPoint(x: long.metres * scale - 1, y: 0),
                    ])
                }
                .stroke(.ink, lineWidth: 2).frame(width: long.metres * scale, height: 5)
                Text(long.name).font(.own(.bold, 13)).foregroundStyle(.ink)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .shadow(color: .black, radius: 2).shadow(color: .black, radius: 1)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
        }
    }
}

/// The three hike screens, as they look right now. One tap picks one.
struct ScreenChoice: View {
    let face: HikeFace
    let done: () -> Void
    @State private var shown = HikeScreen.choice.value
    @Environment(\.screen) private var screen

    var body: some View {
        let scale = screen.between(0.54, 0.6)
        ZStack {
            Color.black
            PageTitle(name: "Hike screen", warning: nil)
            TabView(selection: $shown) {
                ForEach(HikeScreen.allCases) { look in
                    Button {
                        HikeScreen.choice.value = look
                        done()
                    } label: {
                        HikeLook(look: look, face: face)
                            .frame(width: screen.width, height: screen.height)
                            .clipShape(.rect(cornerRadius: screen.corner))
                            .overlay {
                                RoundedRectangle(cornerRadius: screen.corner)
                                    .stroke(Color(hex: 0x54666B), lineWidth: 1.5 / scale)
                            }
                            // Smaller by itself than any text size.
                            .dynamicTypeSize(.large)
                            .scaleEffect(scale)
                            .frame(width: screen.width * scale, height: screen.height * scale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement()
                    .accessibilityLabel(look.name)
                    .accessibilityAddTraits(look == HikeScreen.choice.value ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("look-\(look.rawValue)")
                    .tag(look)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .padding(.top, screen.clock.maxY).padding(.bottom, 34)
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    if shown == HikeScreen.choice.value {
                        Sign.tick.image.frame(width: 17, height: 17).foregroundStyle(.go)
                    }
                    Text(shown.name).font(.own(.heavy, screen.between(17, 19))).foregroundStyle(.ink)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                PageDots(
                    count: HikeScreen.allCases.count, current: HikeScreen.allCases.firstIndex(of: shown) ?? 0,
                    axis: .horizontal)
            }
            .accessibilityHidden(true)
            .padding(.bottom, 9)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: screen.width, height: screen.height)
        .accessibilityAction(.escape, done)
    }
}
