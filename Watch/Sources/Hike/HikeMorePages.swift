import SwiftUI
import TrailKit

/// What is wrong, on every page but the hike screen. Its words are next to the clock, and under it when they are too long for that or
/// the text is large.
struct PageWarning: View {
    let words: HikeWords
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize

    private static func isUnder(_ words: HikeWords, on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Bool {
        textSize.isAccessibilitySize || words.header == nil || !HikeHeader.fits(words, on: screen, isRinged: false)
    }

    /// How much lower the page begins.
    static func height(_ words: HikeWords, on screen: WatchScreen, _ textSize: DynamicTypeSize) -> Double {
        isUnder(words, on: screen, textSize) ? screen.between(22, 26) : 0
    }

    var body: some View {
        let height = Self.height(words, on: screen, textSize)
        ZStack {
            HikeHeader(words: height > 0 ? words.stacked : words)
            if height > 0, let title = words.stacked.title {
                Text(title).font(.own(.heavy, screen.between(18, 21))).lineLimit(1).minimumScaleFactor(0.6)
                    .dynamicTypeSize(.large).foregroundStyle(words.color)
                    .frame(maxWidth: .infinity).frame(height: height).padding(.horizontal, 10)
                    .padding(.top, screen.clock.maxY + 1)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(width: screen.width, height: screen.height)
        .ignoresSafeArea().allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken)
        .accessibilityIdentifier("warning")
    }
}

/// The name of a page next to the clock. While something is wrong that is there instead.
private struct PageTitle: View {
    let name: String
    let loud: HikeWords?
    @Environment(\.screen) private var screen

    var body: some View {
        if let loud {
            PageWarning(words: loud)
        } else {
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
    var loud: HikeWords?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen
    @Environment(\.isLuminanceReduced) private var isDimmed

    private var number: String { Units.height(left ?? hill.up) }
    private var note: String { left == nil ? "up in all" : "still to climb" }

    var body: some View {
        ZStack {
            PageTitle(name: "Climb", loud: loud)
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
            .padding(.top, screen.clock.maxY + 6 + (loud.map { PageWarning.height($0, on: screen, textSize) } ?? 0))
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
    var loud: HikeWords?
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
            PageTitle(name: "Numbers", loud: loud)
            TimelineView(.periodic(from: Date(timeIntervalSince1970: session.recording.startedAt), by: 20)) { time in
                let rows = rows(at: time.date)
                ViewThatFits(in: .vertical) {
                    ForEach([DynamicTypeSize.accessibility2, .xxLarge, .large, .xSmall], id: \.self) { size in
                        list(rows).dynamicTypeSize(...size)
                    }
                }
            }
            .foregroundStyle(isDimmed ? Color(hex: 0x9FB0B2) : .ink)
            .padding(.top, screen.clock.maxY + 4 + (loud.map { PageWarning.height($0, on: screen, textSize) } ?? 0))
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

struct ScaleBar: View {
    /// Points for each meter.
    let scale: Double

    var body: some View {
        if let long = Units.scales.first(where: { $0.metres * scale >= 30 }) ?? Units.scales.last {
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
            PageTitle(name: "Hike screen", loud: nil)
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
