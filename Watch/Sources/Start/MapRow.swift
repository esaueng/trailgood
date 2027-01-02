import SwiftUI
import TrailKit

/// A row of a list: the small map of a trail, and next to it what there is to say.
struct MapRow<Words: View, Flags: View>: View {
    let subject: RowMap.Subject
    @ViewBuilder var words: Words
    /// Under both, where they have room on one line.
    @ViewBuilder var flags: Flags
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.screen) private var screen
    @ScaledMetric private var larger = 1

    var body: some View {
        let side = min((screen.between(30, 36) * larger).rounded(), 56)
        let inside = RowRoom.ofTheApp.inside(screen)
        // Next to a map the largest words would have no room.
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(alignment: .leading, spacing: 3) {
            layout {
                RowMap(subject: subject, side: side).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) { words }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.room, textSize.isAccessibilitySize ? inside : inside - side - 8)
            }
            VStack(alignment: .leading, spacing: 2) { flags }.environment(\.room, inside)
        }
        .asRow(on: screen)
        .font(.words)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Of a trail, a route or a place. Two or three words stay on one line, a little smaller where they have to. More rather
/// take two lines than letters smaller than usual, unless a word has no room on a line: none is broken in two.
struct Name: View {
    /// Nothing else is kept, or SwiftUI would take the name for a new one each time the list is made again.
    private let text: String
    @Environment(\.font) private var font
    @Environment(\.room) private var room
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.legibilityWeight) private var legibility
    #if DEBUG
        @Environment(\.tally) private var tally
    #endif

    init(_ text: String) { self.text = text }

    /// None is broken in two. The one with the most letters is not always the widest.
    private var words: [Substring] { text.split(separator: " ") }

    private struct Look: Hashable {
        let size: DynamicTypeSize
        let isOneLine: Bool
    }
    /// What it is tried in, one after the other. The last one is taken where none has room.
    private var looks: [Look] {
        let sizes = OneLine<Text>.sizes
        // So many words stay on one line.
        return textSize.different(sizes, least: words.count <= 3 ? .xSmall : .large).map {
            Look(size: $0, isOneLine: true)
        }
            + textSize.different(sizes).map { Look(size: $0, isOneLine: false) }
    }

    /// The first with room, where that is known before anything is laid out. Where none has room it is as wide as it needs to be:
    /// rather a little over the edge than a word in two. After a "-" or a "/" it goes on on the next line.
    private var known: (look: Look, least: Double)? {
        guard let room, let font else { return nil }
        let width = WordWidth(font: font, legibility: legibility)
        let (whole, words) = ([text[...]], words)
        if let look = looks.first(where: { look in
            (look.isOneLine ? whole : words).allSatisfy { width.of($0, at: look.size) <= room }
        }) {
            return (look, 0)
        }
        return looks.last.map { look in (look, parts.map { width.of($0, at: look.size) }.max() ?? 0) }
    }

    /// What stays together on a line.
    private var parts: [Substring] {
        words.flatMap { word in
            let ends = word.indices.filter {
                let next = word.index(after: $0)
                return "-/".contains(word[$0]) && next < word.endIndex && word[next].isLetter
            }
            return zip([word.startIndex] + ends.map(word.index(after:)), ends.map(word.index(after:)) + [word.endIndex])
                .map { word[$0..<$1] }
        }
    }

    var body: some View {
        if let (look, least) = known {
            Group {
                if look.isOneLine {
                    Text(text).lineLimit(1).fixedSize()
                } else {
                    Text(text).fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: least, maxWidth: .infinity, alignment: .leading)
                }
            }
            .dynamicTypeSize(...look.size)
        } else {
            tried
        }
    }

    @ViewBuilder private var tried: some View {
        #if DEBUG
            let _ = tally?.count(.tries)
        #endif
        ViewThatFits(in: .horizontal) {
            ForEach(looks, id: \.self) { look in
                VStack(alignment: .leading, spacing: 0) {
                    if look.isOneLine {
                        Text(text).lineLimit(1)
                    } else {
                        // They alone say how wide this has to be.
                        ForEach(words.once, id: \.self) { Text($0).lineLimit(1).fixedSize().frame(height: 0).hidden() }
                        Text(text).fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                }
                .dynamicTypeSize(...look.size)
            }
        }
    }
}

/// "~50 min · 1.7 mi", from the words of the phone. Next to the map that can be too long for one line, and then each half has its
/// own.
struct RowLength: View {
    let text: String
    @Environment(\.room) private var room
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.legibilityWeight) private var legibility

    var body: some View {
        let short = text.inShort
        let halves = short.components(separatedBy: " · ")
        let width = WordWidth(font: .words, legibility: legibility)
        // Only a row has it, and that says how wide it is.
        let room = room ?? 0
        Group {
            if let size = width.first(of: textSize.different([.accessibility5, .small]), where: [short], fit: room) {
                Text(short).lineLimit(1).fixedSize().dynamicTypeSize(...size)
            } else {
                let size = width.first(of: textSize.different(OneLine<Text>.sizes), where: halves, fit: room)
                VStack(alignment: .leading, spacing: 0) { ForEach(halves, id: \.self) { Text($0) } }
                    .lineLimit(size == nil ? nil : 1).dynamicTypeSize(...(size ?? textSize))
            }
        }
        .font(.words).foregroundStyle(.ink)
        .accessibilityElement().accessibilityLabel(text)
    }
}

/// Under the length: how far away it is, and a "?" for all that isn't known of it. Its page has the words for that.
struct RowPlace: View {
    /// m. Nil while nobody knows, or where the list says it already.
    var away: Double?
    /// Instead of that.
    var place: String?
    var doubts: [String] = []

    var body: some View {
        if away != nil || place != nil || !doubts.isEmpty {
            HStack(spacing: 7) {
                if let away { AwayLine(away) } else if let place { Text(place).foregroundStyle(.soft) }
                if !doubts.isEmpty {
                    MarkSign(mark: "?", color: .care)
                        .accessibilityHidden(false).accessibilityLabel(doubts.joined(separator: ", "))
                }
            }
        }
    }
}

/// The last rows of the list, for what is hardly needed twice: a sign and a word.
struct SignRow: View {
    let symbol: String
    let name: String
    /// For VoiceOver.
    let spoken: String

    var body: some View {
        OneLine {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.lake).frame(minWidth: 22)
                Text(name).foregroundStyle(.ink)
            }
        }
        .font(.heading).frame(minHeight: 44)
        .accessibilityElement().accessibilityLabel(spoken)
    }
}

/// The picker, opened from the list.
struct ScreenSetting: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SamplePicker(chosen: HikeScreen.choice.value.screen) { dismiss() }
            // The button to go back would lie on the title. A tap on the one that is used already leads back, as during a hike.
            .navigationBarBackButtonHidden().toolbarVisibility(.hidden, for: .navigationBar)
    }
}
