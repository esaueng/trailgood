import SwiftUI

/// The three hike screens of the watch, each with its picture. What is picked here goes to the watch.
struct HikeScreenChoice: View {
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        let layout =
            isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        // As on a watch where nobody has picked one: that has the ring.
        let current = HikeScreen.choice.value.screen
        layout {
            ForEach(HikeScreen.allCases) { look in
                Button {
                    // Another tap on it would only make it newer.
                    if look != current || !HikeScreen.choice.isChosen { HikeScreen.choice.pick(look) }
                } label: {
                    face(look, isOn: look == current)
                        .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
                }
                .buttonStyle(WordsButton())
                .accessibilityLabel(look.name)
                .accessibilityHint(look.text)
                .accessibilityAddTraits(look == current ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hike screen")
    }

    private func face(_ look: HikeScreen, isOn: Bool) -> some View {
        VStack(alignment: textSize.isAccessibilitySize ? .leading : .center, spacing: 5) {
            Image(decorative: look.picture).resizable().scaledToFit()
                .frame(maxWidth: 104)
                .padding(5)
                .overlay { RoundedRectangle(cornerRadius: 30).strokeBorder(isOn ? Color.lake : .clear, lineWidth: 2.5) }
            HStack(spacing: 5) {
                // Not only by its color.
                if isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)) }
                Text(look.name).font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout))
            }
            .foregroundStyle(isOn ? Color.lake : .ink)
        }
    }
}

extension HikeScreen {
    fileprivate var picture: String {
        switch self {
        case .ring: "LookRing"
        case .map: "LookMap"
        case .number: "LookNumber"
        }
    }

    /// For whoever doesn't see the picture.
    fileprivate var text: String {
        switch self {
        case .ring: "The walk around the edge, with the map and one number in it."
        case .map: "The map over the whole screen, and what is left under it."
        case .number: "One large number, and the climb of the walk."
        }
    }
}
