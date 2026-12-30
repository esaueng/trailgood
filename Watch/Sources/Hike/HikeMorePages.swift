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

/// "Way back" with its word, and the signs for a break and the end, which everybody knows. All of them are in sight at once whatever
/// the text size, and always in the same places.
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
                        label(main.name, main.symbol, wide, height - Self.gap - low)
                    }
                    .buttonStyle(Tile(isMain: true))
                }
                row {
                    Button(action: pause) { sign("pause.fill", half, low) }.accessibilityLabel("Pause")
                    Button(action: end) { sign("stop.fill", half, low) }.accessibilityLabel("End")
                }
                .buttonStyle(Tile())
            }
        }

        /// As large as the button has room for.
        private func sign(_ symbol: String, _ width: Double, _ height: Double) -> some View {
            Image(systemName: symbol).font(.system(size: min(height * 0.5, 40), weight: .heavy)).foregroundStyle(.lake)
                .frame(minWidth: width, minHeight: height)
        }

        private func label(_ name: String, _ symbol: String, _ width: Double, _ height: Double) -> some View {
            VStack(spacing: 2) {
                if let sign = look.sign {
                    Image(systemName: symbol).font(.system(size: screen.between(26, 30) * sign, weight: .heavy))
                        .foregroundStyle(.onLake)
                }
                Text(name).font(.own(.bold, screen.between(20, 23) * look.words)).lineLimit(1).fixedSize()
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
            if let warning { warning }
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

/// How far, how long, how fast, the heart rate, and when it gets dark.
struct NumbersPage: View {
    let session: HikeSession
    /// Nil until it is measured.
    var heart: HeartRate?
    var warning: PageWarning?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen
    @Environment(\.isLuminanceReduced) private var isDimmed

    /// The first with which all rows fit is taken. With the heart rate or a warning there is less room for each.
    private static let sizes: [DynamicTypeSize] = [
        .accessibility2, .accessibility1, .xxLarge, .xLarge, .large, .medium, .xSmall,
    ]

    private struct Row: Identifiable {
        let id: Int
        let value: String
        /// After it, where the number alone could be anything.
        var unit: String?
        var symbol: String?
        let spoken: String
    }

    private func rows(at now: Date) -> [Row] {
        let seconds = session.recording.duration(at: now.timeIntervalSince1970)
        let pace = session.tracker.currentPace
        let distance = Units.long(session.tracker.distance)
        let time = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        var rows = [
            Row(id: 0, value: distance, spoken: "\(Units.spoken(distance)), hiked"),
            Row(id: 1, value: Units.time(seconds), spoken: "\(time), time"),
            Row(
                id: 2, value: pace.map { Units.pace($0) } ?? "–", unit: Units.paceUnit,
                spoken: pace.map { Units.paceSpoken($0) } ?? "Pace not known"),
        ]
        if let heart {
            let text = HeartText(heart, at: now.timeIntervalSince1970)
            rows.append(Row(id: 3, value: text.number, symbol: "heart.fill", spoken: text.spoken))
        }
        let place = session.tracker.lastFix?.coordinate ?? session.hike.start
        if let sunset = place.flatMap({ Daylight(on: now, at: $0)?.sunset }) {
            // Nobody takes it for the morning.
            let brief = sunset.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
            rows.append(
                Row(
                    id: 4, value: brief, symbol: "sunset.fill",
                    spoken: "Sunset at \(Units.clock(sunset.timeIntervalSince1970))"))
        }
        return rows
    }

    var body: some View {
        ZStack {
            if let warning { warning }
            TimelineView(.periodic(from: Date(timeIntervalSince1970: session.recording.startedAt), by: 10)) { time in
                let rows = rows(at: time.date)
                ViewThatFits(in: .vertical) {
                    ForEach(Self.sizes, id: \.self) { size in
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
                    Group {
                        if let unit = row.unit { Text(unit) }
                        if let symbol = row.symbol { Image(systemName: symbol) }
                    }
                    .font(.own(.semibold, screen.between(16, 18)))
                    .foregroundStyle(isDimmed ? Color(hex: 0x9FB0B2) : .soft)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityElement()
                .accessibilityLabel(row.spoken)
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
