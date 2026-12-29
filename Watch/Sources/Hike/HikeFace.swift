import SwiftUI
import TrailKit

/// Everything the hike screen shows at one moment, for all three looks.
struct HikeFace {
    var words: HikeWords
    /// Something that is wrong with the recording.
    var problems: [String] = []
    /// While a warning that was read is still true.
    var edge: BandText.Tone?
    var line: WalkLine?
    var way = WalkLine.Way.onward
    var hill: HillShape?
    var map: HikeMap
    /// Whether anybody knows where the hiker is.
    var isHere = true
    var isDimmed = false

    var mood: WalkLine.Piece.Kind.Mood { isDimmed ? .dimmed : isHere ? .bright : .faded }

    /// Which way to go, degrees from straight on. Nil where the words give no direction.
    var turn: Double? { words.text.sign == .arrow ? words.text.turn : words.text.way }

    var ring: RingView.Shown {
        if let edge { return .warning(edge == .red ? .stop : isDimmed ? Color(hex: 0xB4851F) : .amber) }
        guard let line, line.here != nil || !line.closed.isEmpty || !isHere else { return .toward(turn: turn) }
        return .walk(line, way)
    }

    /// Whether the dimmed screen has to be drawn again: what it says is another thing, or the hiker is clearly somewhere else.
    func isWorthDrawing(after old: HikeFace) -> Bool {
        words != old.words || problems != old.problems || edge != old.edge || isHere != old.isHere
            || line?.closed != old.line?.closed || way != old.way || map.hasMoved(from: old.map, 30)
    }
}

/// The last face, for the dimmed screen: it is only drawn again when it is worth it.
@MainActor final class StillFace {
    private var last: HikeFace?

    func face(_ new: HikeFace) -> HikeFace {
        if new.isDimmed, let last, last.isDimmed, !new.isWorthDrawing(after: last) { return last }
        last = new
        return new
    }
}

/// What the map around the hiker is drawn from.
struct HikeMap {
    let ground: MapGround
    var walked: [[Coordinate]] = []
    var back: [Coordinate] = []
    var ahead: [[Coordinate]]?
    var me: DrawnMap.Me?
    var toTrail: Coordinate?

    /// m
    func hasMoved(from old: HikeMap, _ limit: Double) -> Bool {
        guard let me, let last = old.me else { return (me == nil) != (old.me == nil) }
        return me.place.distance(to: last.place) >= limit
    }

    @MainActor func drawn(_ sight: DrawnMap.Sight, _ mood: DrawnMap.Mood = .bright, margin: EdgeInsets? = nil)
        -> DrawnMap
    {
        var map = DrawnMap(ground: ground, walked: walked, back: back, ahead: ahead, me: me, toTrail: toTrail)
        (map.sight, map.mood) = (sight, mood)
        if let margin { map.margin = margin }
        return map
    }
}

/// The map around the hiker. It is only drawn again when that would be seen.
private struct NearMap: View, Equatable {
    let map: HikeMap
    let mood: DrawnMap.Mood
    let scale: Double
    let height: Double

    var body: some View {
        map.drawn(
            map.me == nil ? .whole : .around(scale: scale, height: height), mood,
            margin: EdgeInsets(top: 44, leading: 26, bottom: 84, trailing: 26))
    }

    /// Where it is in points of the screen, and which way is up.
    private struct Look: Equatable {
        var x = 0.0
        var y = 0.0
        var facing: Double?
        var isOld = false
    }
    private var look: Look {
        guard let me = map.me else { return Look() }
        let place = map.ground.point(me.place)
        return Look(
            x: (place.x * scale).rounded(), y: (place.y * scale).rounded(),
            facing: me.facing.map { ($0 / 3).rounded() },
            isOld: me.isOld)
    }

    static nonisolated func == (a: NearMap, b: NearMap) -> Bool {
        MainActor.assumeIsolated {
            a.map.ground === b.map.ground && a.mood == b.mood && a.scale == b.scale && a.height == b.height
                && (a.map.me == nil) == (b.map.me == nil) && a.look == b.look
                && a.map.back.isEmpty == b.map.back.isEmpty && a.map.toTrail == b.map.toTrail
                && (a.map.ahead == nil) == (b.map.ahead == nil)
        }
    }
}

// MARK: The three looks

/// One of the three, without anything that can be tapped.
struct HikeLook: View {
    let look: HikeScreen
    let face: HikeFace
    /// Large text has no room next to the clock.
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen

    var body: some View {
        ZStack {
            switch look {
            case .ring:
                map(0.3, words.title == nil ? 0.47 : 0.36)
                shade([(0, 0.8), (0.14, 0.6), (0.27, 0)])
                WordsAtTheBottom(face: face, words: words, side: 20, bottom: screen.between(14, 19))
                RingView(shown: face.ring, mood: face.mood, isHere: face.isHere).equatable()
            case .map:
                map(0.36, words.title == nil ? 0.5 : 0.36)
                shade([(0, 0.8), (0.24, 0)])
                WordsAtTheBottom(face: face, words: words, isInTwo: true, side: 17, bottom: screen.between(12, 15))
                edge
            case .number:
                edge
                BigNumber(face: face, words: words)
            }
            HikeHeader(words: words, isRinged: look == .ring || face.edge != nil, isDimmed: face.isDimmed)
        }
        .frame(width: screen.width, height: screen.height)
        .background(.black)
        .foregroundStyle(face.isDimmed ? Color(hex: 0x9FB0B2) : .ink)
    }

    private var words: HikeWords {
        let isTooLong = !HikeHeader.fits(face.words, on: screen, isRinged: look == .ring || face.edge != nil)
        return isTooLong || textSize.isAccessibilitySize ? face.words.stacked : face.words
    }

    /// Off the trail closer, so that the way back to it is on the screen.
    private func map(_ scale: Double, _ height: Double) -> some View {
        let mood: DrawnMap.Mood = face.isDimmed ? .dimmed : face.isHere ? .bright : .faded
        return NearMap(map: face.map, mood: mood, scale: face.map.toTrail == nil ? scale : 0.52, height: height)
            .equatable()
            .accessibilityHidden(true)
    }

    private func shade(_ stops: [(at: Double, dark: Double)]) -> some View {
        LinearGradient(
            stops: stops.map { .init(color: .black.opacity($0.dark), location: $0.at) }, startPoint: .top,
            endPoint: .bottom
        ).allowsHitTesting(false)
    }

    /// Only the ring has one all the time.
    @ViewBuilder private var edge: some View {
        if face.edge != nil { RingView(shown: face.ring, mood: face.mood).equatable() }
    }
}

/// The sign and the word next to the clock.
struct HikeHeader: View {
    let words: HikeWords
    var isRinged = false
    var isDimmed = false
    @Environment(\.screen) private var screen

    private static func size(on screen: WatchScreen) -> Double { screen.between(13, 14.5) }

    /// From the edge or the sign to the clock. watchOS puts a small sign of its own in front of that, such as the one for an
    /// iPhone that isn't there.
    private static func room(_ words: HikeWords, on screen: WatchScreen, isRinged: Bool, at time: Date) -> Double {
        let sign = words.text.sign == nil ? 0 : size(on: screen) + 1 + gap
        return screen.clock(at: time).minX - 14 - 2 - screen.side(ringed: isRinged) - sign
    }
    private static let gap = 3.0
    /// So much smaller it can still be read.
    private static let least = 0.8

    /// Whether the word has room between the edge and the clock.
    static func fits(_ words: HikeWords, on screen: WatchScreen, isRinged: Bool, at time: Date = .now) -> Bool {
        guard let header = words.header else { return true }
        let size = size(on: screen)
        let font = UIFont(name: "NationalPark-Bold", size: size) ?? .boldSystemFont(ofSize: size)
        let width = (header as NSString).size(withAttributes: [.font: font]).width
        return width * least <= room(words, on: screen, isRinged: isRinged, at: time)
    }

    var body: some View {
        HStack(spacing: Self.gap) {
            if let sign = words.text.sign {
                let side = words.header == nil ? 20 : Self.size(on: screen) + 1
                sign.image.scaledToFit().frame(width: side, height: side).rotationEffect(.degrees(words.text.turn))
            }
            if let header = words.header {
                Text(header).font(.own(.bold, Self.size(on: screen))).lineLimit(1).minimumScaleFactor(Self.least)
                    .frame(
                        width: Self.room(words, on: screen, isRinged: isRinged, at: .now), height: 20,
                        alignment: .leading)
            }
        }
        // The clock stays as it is, so what is next to it does too.
        .dynamicTypeSize(.large)
        .foregroundStyle(words.color(isDimmed: isDimmed))
        .frame(height: 20)
        .padding(.leading, screen.side(ringed: isRinged))
        .padding(.top, screen.clock.midY - 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// How far text grows with the text size of the watch: the number, and the lines around it.
struct TextLimits: Hashable {
    var large: DynamicTypeSize
    var small: DynamicTypeSize

    /// The first that fits is taken. The number is large anyway, so it gives way first.
    static let all: [TextLimits] = [
        .init(large: .accessibility5, small: .accessibility5), .init(large: .xxLarge, small: .accessibility5),
        .init(large: .large, small: .accessibility3), .init(large: .large, small: .accessibility1),
        .init(large: .large, small: .xxLarge), .init(large: .large, small: .large), smallest,
    ]
    static let smallest = TextLimits(large: .xSmall, small: .xSmall)
}

/// The number and what it counts, with what matters more over it.
private struct WordsAtTheBottom: View {
    let face: HikeFace
    let words: HikeWords
    var isInTwo = false
    let side: Double
    let bottom: Double
    @Environment(\.screen) private var screen

    var body: some View {
        // Under the clock, however much there is to say.
        ViewThatFits(in: .vertical) {
            ForEach(TextLimits.all, id: \.self) { limits in
                HikeWordsView(words: words, problems: face.problems, isInTwo: isInTwo, turn: face.turn, limits: limits)
            }
        }
        .padding(.horizontal, side)
        .padding(.bottom, bottom)
        // The map fades out under them, however many they are.
        .background { WordsGround() }
        .frame(maxHeight: screen.height - screen.clock.maxY, alignment: .bottom)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .environment(\.isLuminanceReduced, face.isDimmed)
    }
}

/// Under the time, where something scrolls there.
struct ClockGround: View {
    /// Where there is a warning: how far it goes on under the time. Nothing shines through behind it.
    var under: Double?
    @Environment(\.screen) private var screen

    var body: some View {
        let height = screen.clock.maxY + (under.map { $0 + 6 } ?? 10)
        let black = under.map { (screen.clock.maxY + 1 + $0) / height } ?? 0.6
        LinearGradient(
            stops: [.init(color: .black, location: black), .init(color: .clear, location: 1)], startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Between a map and the words over it. It begins a little above them.
struct WordsGround: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                .frame(height: 34)
            LinearGradient(colors: [.black.opacity(0.8), .black.opacity(0.93)], startPoint: .top, endPoint: .bottom)
        }
        .padding(.top, -28)
    }
}

/// All the words of a hike screen but those next to the clock.
struct HikeWordsView: View {
    let words: HikeWords
    var problems: [String] = []
    /// Two numbers next to each other, where there is a time.
    var isInTwo = false
    var turn: Double?
    let limits: TextLimits
    /// Of the number and of the line under it.
    var sizes: (number: Double, line: Double)?
    @Environment(\.screen) private var screen
    @Environment(\.isLuminanceReduced) private var isDimmed

    private var plain: Color { isDimmed ? Color(hex: 0x9FB0B2) : .ink }
    private var number: Double { sizes?.number ?? screen.between(33, 40) }
    private var small: Double { sizes?.line ?? screen.between(14, 15) }

    var body: some View {
        VStack(spacing: 1) {
            if let closed = words.closed {
                HStack(spacing: 4) {
                    Sign.closed.image.frame(width: 14, height: 14).offset(y: 1.5)
                    line(closed)
                }
                .foregroundStyle(isDimmed ? WalkLine.Piece.Kind.closed.color(.dimmed) : .stop)
            }
            if let title = words.title {
                // One line of a few words, however large they are.
                let isShort = title.count <= 14
                Text(title).font(.own(.heavy, words.number == nil ? 22 : 18, like: .title3)).lineHeight(.tight)
                    .lineLimit(isShort ? 1 : nil).minimumScaleFactor(isShort ? 0.5 : 0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...limits.small)
                    .foregroundStyle(words.text.tone == .ink ? plain : words.color(isDimmed: isDimmed))
            }
            if isInTwo, let first = words.number, let time = words.time {
                let left = pair(first, words.short ?? "", .leading)
                let right = pair(time, words.timeName ?? "", .trailing)
                // The left one is mostly narrow, which is room for the right one to stay on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        left.fixedSize()
                        Spacer(minLength: 8)
                        right.fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        left
                        Spacer(minLength: 0)
                        right
                    }
                }
            } else {
                if let first = words.number {
                    HStack(spacing: 6) {
                        // Where the header has it, it is small there.
                        if let turn, isInTwo || words.text.way != nil {
                            Sign.arrow.image.frame(width: number * 0.7, height: number * 0.7).rotationEffect(
                                .degrees(turn))
                        }
                        Text(first).font(.own(.heavy, number, like: .title)).lineHeight(.tight).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6).dynamicTypeSize(...limits.large)
                    }
                }
                if let note = words.note {
                    // Without a number it is what there is to read.
                    line(note, isLarge: words.number == nil && words.title == nil)
                }
            }
            ForEach(problems, id: \.self) { line($0).foregroundStyle(.care).padding(.top, 2) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func line(_ text: String, isLarge: Bool = false) -> some View {
        Text(text).font(.own(isLarge ? .bold : .semibold, isLarge ? small + 3 : small)).lineHeight(.tight)
            .monospacedDigit().fixedSize(horizontal: false, vertical: true).dynamicTypeSize(...limits.small)
    }

    private func pair(_ number: String, _ name: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(number).font(.own(.heavy, screen.between(20, 24), like: .title3)).lineHeight(.tight).monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6).dynamicTypeSize(...limits.large)
            line(name).multilineTextAlignment(side == .leading ? .leading : .trailing)
        }
    }
}

/// One number over the climb of the walk. Where a direction matters more, the arrow is there instead.
private struct BigNumber: View {
    let face: HikeFace
    let words: HikeWords
    @Environment(\.screen) private var screen

    var body: some View {
        let isRinged = face.edge != nil
        VStack(spacing: 4) {
            ViewThatFits(in: .vertical) {
                ForEach(TextLimits.all, id: \.self) { limits in
                    HikeWordsView(
                        words: words, problems: face.problems, limits: limits,
                        sizes: (screen.between(45, 57), screen.between(15, 17)))
                }
            }
            // Next to the dots of the pages.
            .padding(.horizontal, isRinged ? screen.between(20, 24) : screen.between(13, 17))
            .frame(maxHeight: .infinity)
            picture
        }
        .padding(.top, screen.clock.maxY)
        .padding(.bottom, isRinged ? 20 : 16)
        .environment(\.isLuminanceReduced, face.isDimmed)
    }

    @ViewBuilder private var picture: some View {
        let high = screen.height * 0.27
        if let turn = face.turn, words.text.way == nil {
            Sign.arrow.image.frame(width: high, height: high).rotationEffect(.degrees(turn))
                .foregroundStyle(words.color(isDimmed: face.isDimmed))
                .accessibilityHidden(true)
        } else if face.edge == nil, let line = face.line {
            if let hill = face.hill {
                HillView(hill: hill, line: line, way: face.way, mood: face.mood, isHere: face.isHere).equatable()
                    .frame(height: high)
            } else {
                WayBar(line: line, way: face.way, mood: face.mood, isHere: face.isHere).equatable()
                    .frame(height: high * 0.6)
            }
        }
    }
}

/// Which of the pages this is. Drawn here, as the one of watchOS would lie on the ring.
struct PageDots: View {
    let count: Int
    let current: Int
    var axis = Axis.vertical
    var side = 5.0

    var body: some View {
        let dots = ForEach(0..<count, id: \.self) { i in
            let isLong = i == current && axis == .vertical
            Capsule().fill(.white.opacity(i == current ? 1 : 0.4)).frame(width: 5, height: isLong ? 9 : 5)
        }
        Group {
            if axis == .vertical {
                VStack(spacing: 4) { dots }.padding(.trailing, side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            } else {
                HStack(spacing: 5) { dots }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
