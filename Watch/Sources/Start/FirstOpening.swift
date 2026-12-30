import SwiftUI

/// What comes before the list of trails when the app is new: the hike screen, and then the trails near you.
struct FirstOpening: View {
    let step: WatchModel.FirstStep
    @Environment(WatchModel.self) private var model

    var body: some View {
        switch step {
        case .screen: SamplePicker(chosen: nil) { model.hasPickedScreen() }
        case .place: NearYouQuestion()
        }
    }
}

/// Says what the location is for, before watchOS asks about it.
private struct NearYouQuestion: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen

    var body: some View {
        // So that nothing runs through the clock while it scrolls.
        NavigationStack {
            FirstView(alignment: .center) {
                Text("Find trails near you").font(.own(.heavy, screen.between(19, 23), like: .title3))
                    .lineHeight(.tight).accessibilityAddTraits(.isHeader)
                Text("Your place stays on your watch and iPhone.").font(.words)
            } button: {
                Button {
                    model.hasAnswered(wantsNearest: true)
                } label: {
                    Text(Self.nearest).font(font)
                }
                .buttonStyle(MainButton(height: screen.startHeight)).handGestureShortcut(.primaryAction)
            } rest: {
                Button {
                    model.hasAnswered(wantsNearest: false)
                } label: {
                    // Its letters are as large as those of the longer one.
                    ZStack {
                        Text(Self.nearest).hidden()
                        Text("All of Michigan")
                    }
                    .font(font)
                }
                .buttonStyle(OutlineButton(height: screen.startHeight))
                .accessibilityLabel("All of Michigan")
            }
            .multilineTextAlignment(.center)
        }
        .background(.black)
        .accessibilityIdentifier("near-you")
    }

    private static let nearest = "Show the nearest"
    /// So that it has room on one line.
    private var font: Font { .own(.bold, screen.between(17, 19), like: .title3) }
}
