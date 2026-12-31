import SwiftUI
import TrailKit

/// What the watch says in fewer letters than the phone, or with a sign that everybody knows. That is only for the eyes: VoiceOver
/// has all the words.
extension String {
    /// "~1¾ h · 3.6 mi" for "About 1¾ hours · 3.6 mi", and "left · ~50 min" for "left, about 50 min".
    var inShort: String {
        replacing(", about ", with: " · ~").replacing("About ", with: "~")
            .replacing("You’re at the start.", with: "At the start")
            .replacing("\u{00A0}hours", with: "\u{00A0}h").replacing("\u{00A0}hour", with: "\u{00A0}h")
    }
}

extension StartQuestion {
    /// Most likely started by accident. The buttons say the rest.
    static let tooShort = StartQuestion(title: "Too short to save", texts: [])

    static func end(_ distance: Double, _ time: Double) -> StartQuestion {
        StartQuestion(title: "End hike?", texts: ["\(Units.long(distance)) · \(Units.span(time))"])
    }
}

/// How far away something is: the arrow of a place, and the number.
struct AwayLine: View {
    /// m
    let away: Double
    var isHere: Bool

    /// Of a trail or a route, before a hike.
    init(_ away: Double) { (self.away, isHere) = (away, away <= Hike.there) }
    /// - Parameter there: Nearer than this nobody asks how far it is, m.
    init(_ away: Double, there: Double) { (self.away, isHere) = (away, away < there) }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "location.fill").imageScale(.small)
            Text(isHere ? "Here" : Units.far(away))
        }
        .lineLimit(1)
        .foregroundStyle(.soft)
        .accessibilityElement().accessibilityLabel(isHere ? "You’re here" : "\(Units.far(away)) away")
        .accessibilityAddTraits(.isStaticText)
    }
}

/// In place of words on a button, while something is looked for. VoiceOver says what.
struct Waiting: View {
    let words: String

    var body: some View {
        ProgressView().tint(.onLake).frame(width: 26, height: 26).accessibilityLabel(words)
    }
}

/// A button with a sign that everybody knows, next to a wide one with words and as high as that.
struct SignButton: View {
    let symbol: String
    /// For VoiceOver.
    let name: String
    let width: Double
    let height: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: min(width, height) * 0.46, weight: .semibold))
                .frame(maxWidth: width, minHeight: height, maxHeight: .infinity)
        }
        .buttonStyle(Look())
        .accessibilityLabel(name)
    }

    private struct Look: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.foregroundStyle(.lake)
                .background(.mist, in: .rect(cornerRadius: MainButton.corner))
                .contentShape(.rect(cornerRadius: MainButton.corner))
                .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.6)
        }
    }
}
