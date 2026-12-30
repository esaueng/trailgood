import SwiftUI
import TrailKit

/// A row of a list: the small map of a trail, and next to it what there is to say.
struct MapRow<Words: View, Flags: View>: View {
    let subject: RowMap.Subject
    @ViewBuilder var words: Words
    /// Under both, where they have room on one line.
    @ViewBuilder var flags: Flags
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric private var side = 36

    var body: some View {
        // Next to a map the largest words would have no room.
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(alignment: .leading, spacing: 3) {
            layout {
                RowMap(subject: subject, side: min(side.rounded(), 56)).padding(.top, 2)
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
/// take two lines than letters smaller than usual.
struct Name: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        OneLine(least: text.split(separator: " ").count <= 3 ? .xSmall : .large) { Text(text) }
    }
}

/// "About 50 min · 1.7 mi". Next to the map that can be too long for one line, and then each half has its own.
struct RowLength: View {
    let text: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1)
            OneLine(least: .xSmall) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(text.components(separatedBy: " · "), id: \.self) { Text($0) }
                }
            }
        }
        .foregroundStyle(.ink)
        .accessibilityElement().accessibilityLabel(text)
    }
}

/// The last row of the list: which hike screen it is, and the way to another one.
struct ScreenRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            OneLine { Text("Hike screen") }.font(.heading).lineHeight(.tight).foregroundStyle(.ink)
            Text(HikeScreen.choice.value.screen.name).font(.words).foregroundStyle(.soft)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hike-screen")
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
