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
        // Next to a map the largest words would have no room.
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(alignment: .leading, spacing: 3) {
            layout {
                RowMap(subject: subject, side: min((screen.between(30, 36) * larger).rounded(), 56)).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) { words }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Of the same size.
            OneLine(least: .xSmall) { VStack(alignment: .leading, spacing: 2) { flags } }
        }
        .font(.words)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Of a trail, a route or a place. Two or three words stay on one line, a little smaller where they have to. More rather
/// take two lines than letters smaller than usual, unless a word has no room on a line: none is broken in two.
struct Name: View {
    private let text: String
    /// So many stay on one line.
    private let isShort: Bool
    private let longest: Substring

    init(_ text: String) {
        let words = text.split(separator: " ")
        (self.text, isShort) = (text, words.count <= 3)
        longest = words.max { $0.count < $1.count } ?? ""
    }

    private struct Look: Hashable {
        let size: DynamicTypeSize
        let isOneLine: Bool
    }
    private static let sizes: [DynamicTypeSize] = [
        .accessibility5, .accessibility3, .accessibility1, .xxxLarge, .xLarge, .large, .small, .xSmall,
    ]
    private var looks: [Look] {
        Self.sizes.filter { $0 >= (isShort ? .xSmall : .large) }.map { Look(size: $0, isOneLine: true) }
            + Self.sizes.map { Look(size: $0, isOneLine: false) }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(looks, id: \.self) { look in
                VStack(alignment: .leading, spacing: 0) {
                    if look.isOneLine {
                        Text(text).lineLimit(1)
                    } else {
                        // It alone says how wide this has to be.
                        Text(longest).lineLimit(1).fixedSize().frame(height: 0).hidden()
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

    var body: some View {
        let short = text.inShort
        ViewThatFits(in: .horizontal) {
            Text(short).lineLimit(1)
            Text(short).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.small)
            OneLine(least: .xSmall) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(short.components(separatedBy: " · "), id: \.self) { Text($0) }
                }
            }
        }
        .foregroundStyle(.ink)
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
