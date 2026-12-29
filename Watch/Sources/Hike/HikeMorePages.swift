import SwiftUI
import TrailKit

/// What is wrong, on every page but the hike screen. Its words are next to the clock, and under it when they are too long for that or
/// the text is large.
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

    /// Whether it needs the place next to the clock.
    var isNextToTheClock: Bool { words != nil }

    /// Of the title under the clock. 0 when it fits next to it.
    private func titleHeight(on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        guard let words else { return 0 }
        let fits = words.header != nil && HikeHeader.fits(words, on: screen, isRinged: false)
        return textSize.isAccessibilitySize || !fits ? screen.between(22, 26) : 0
    }

    private func closedHeight(on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        closed == nil ? 0 : Self.closedSize(on: screen, textSize) + 5
    }

    /// Of the letters. The line is one of a few words, so it can't grow much.
    static func closedSize(on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        textSize.isAccessibilitySize ? screen.between(17, 20) : screen.between(14, 16)
    }

    /// How much lower the page begins.
    func height(on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        titleHeight(on: screen, textSize) + closedHeight(on: screen, textSize)
    }

    var body: some View {
        let height = titleHeight(on: screen, textSize)
        ZStack {
            if let words { HikeHeader(words: height > 0 ? words.stacked : words) }
            VStack(spacing: 0) {
                if height > 0, let words, let title = words.stacked.title {
                    Text(title).font(.own(.heavy, screen.between(18, 21))).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(words.color).frame(height: height)
                }
                if let closed {
                    HStack(spacing: 4) {
                        Sign.closed.image.frame(width: 14, height: 14)
                        Text(closed).font(.own(.bold, Self.closedSize(on: screen, textSize))).lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(.stop).frame(height: closedHeight(on: screen, textSize))
                }
            }
            .dynamicTypeSize(.large)
            .frame(maxWidth: .infinity).padding(.horizontal, 10)
            .padding(.top, screen.clock.maxY + 1)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: screen.width, height: screen.height)
        .ignoresSafeArea().allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words?.spoken ?? closed.map(Units.spoken) ?? "")
        .accessibilityIdentifier(words == nil ? "closed-part" : "warning")
    }
}

/// The name of a page next to the clock. While something is wrong that is there instead.
private struct PageTitle: View {
    let name: String
    let warning: PageWarning?
    @Environment(\.screen) private var screen

    var body: some View {
        if let warning { warning }
        if warning?.isNextToTheClock != true {
            Text(name).font(.own(.bold, screen.between(15, 17))).foregroundStyle(.ink).dynamicTypeSize(.large)
                .frame(height: 20)
                .padding(.leading, screen.side(ringed: false)).padding(.top, screen.clock.midY - 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityHidden(true)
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
