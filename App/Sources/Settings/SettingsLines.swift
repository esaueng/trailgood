import SwiftUI
import TrailKit

/// The name of a page in Settings. Its button leads back to there, or closes it when it was opened from somewhere else.
struct SettingsTitle: View {
    let title: String
    @Environment(AppModel.self) private var model

    var body: some View { PageTitle(title: title, isUnder: model.frame.pages.contains(.settings)) }
}

/// Over a list.
struct GroupName: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Text(name).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).foregroundStyle(.soft)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 24).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Under a list, or alone.
struct SmallPrint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(.soft).padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lines on one ground, with a rule between each two.
struct SettingsList<Lines: View>: View {
    @ViewBuilder let lines: Lines

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: lines) { lines in
                ForEach(lines) { line in
                    if line.id != lines.first?.id {
                        Rectangle().fill(.rule).frame(height: 1).padding(.leading, 16)
                    }
                    line
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.mist, in: .rect(cornerRadius: 20))
    }
}

/// What a line says: its sign, its name, a little more under it, and how it is now.
struct LineFace: View {
    var sign: String?
    let name: String
    var text: String?
    var value: String?
    var color = Color.ink
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            if let sign, !textSize.isAccessibilitySize {
                Image(systemName: sign).font(.system(size: 18, weight: .semibold)).foregroundStyle(.lake)
                    .frame(width: 24).accessibilityHidden(true)
            }
            // The value goes under the name where both don't fit, and always with the largest text: next to it the words would
            // have room for a few letters only.
            ViewThatFits(in: .horizontal) {
                if !textSize.isAccessibilitySize {
                    HStack(spacing: 10) {
                        words.layoutPriority(1)
                        Spacer(minLength: 0)
                        if let value { Text(value).foregroundStyle(.soft).lineLimit(1).fixedSize() }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    words
                    if let value { Text(value).foregroundStyle(.soft) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).fontWeight(.semibold).foregroundStyle(color)
            if let text {
                // It never asks for more width than there is.
                Text(text).font(.subheadline).foregroundStyle(.soft).frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    fileprivate func line() -> some View {
        padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(.rect)
    }
}

/// Opens a page.
struct PageLine: View {
    let sign: String?
    let name: String
    var value: String?
    let page: Frame.Page
    let stop: SheetModel.Stop
    @Environment(AppModel.self) private var model

    /// - Parameter stop: How high the sheet is then. With the largest text always at its tallest.
    init(
        _ name: String, _ value: String? = nil, sign: String? = nil, page: Frame.Page, at stop: SheetModel.Stop = .tall
    ) {
        (self.sign, self.name, self.value, self.page, self.stop) = (sign, name, value, page, stop)
    }

    var body: some View {
        Button { model.frame.open(page, at: model.frame.sheet.opensTall ? .tall : stop) } label: {
            HStack(spacing: 10) {
                LineFace(sign: sign, name: name, value: value)
                Image(systemName: "chevron.forward").font(.system(size: 14, weight: .bold)).foregroundStyle(.lake)
                    .accessibilityHidden(true)
            }
            .line()
        }
        .buttonStyle(WordsButton())
        .accessibilityLabel(value.map { "\(name), \(Units.spoken($0))" } ?? name)
    }
}

/// Turns something on or off.
struct SwitchLine: View {
    let sign: String?
    let name: String
    let text: String?
    @Binding var isOn: Bool

    init(_ name: String, _ text: String? = nil, sign: String? = nil, isOn: Binding<Bool>) {
        (self.sign, self.name, self.text, _isOn) = (sign, name, text, isOn)
    }

    var body: some View {
        Toggle(isOn: $isOn) { LineFace(sign: sign, name: name, text: text) }
            .tint(.lake).line()
            .accessibilityLabel([name, text].compactMap(\.self).joined(separator: ". "))
            .accessibilityIdentifier(name)
    }
}

/// Says how something is.
struct FactLine: View {
    let name: String
    let value: String?
    let text: String?

    init(_ name: String, _ value: String? = nil, _ text: String? = nil) {
        (self.name, self.value, self.text) = (name, value, text)
    }

    var body: some View {
        LineFace(name: name, text: text, value: value).line().accessibilityElement(children: .combine)
    }
}

/// Does something right here.
struct ActionLine: View {
    let name: String
    let text: String?
    let color: Color
    let act: () -> Void

    init(_ name: String, _ text: String? = nil, color: Color = .lake, act: @escaping () -> Void) {
        (self.name, self.text, self.color, self.act) = (name, text, color, act)
    }

    var body: some View {
        Button(action: act) { LineFace(name: name, text: text, color: color).line() }.buttonStyle(WordsButton())
    }
}

/// Opens something outside of TrailGood. Most of it needs a connection, and TrailGood itself still doesn't.
struct AwayLine: View {
    let name: String
    let text: String?
    let url: URL?
    @Environment(\.openURL) private var openURL

    init(_ name: String, _ text: String? = nil, to url: String) {
        (self.name, self.text, self.url) = (name, text, URL(string: url))
    }

    var body: some View {
        Button { if let url { openURL(url) } } label: {
            HStack(spacing: 10) {
                LineFace(name: name, text: text)
                Image(systemName: "arrow.up.forward").font(.system(size: 14, weight: .bold)).foregroundStyle(.lake)
                    .accessibilityHidden(true)
            }
            .line()
        }
        .buttonStyle(WordsButton())
        .accessibilityAddTraits(.isLink)
    }
}

/// One of two or three, next to each other, or below each other with the largest text.
struct Segments<Choice: Hashable>: View {
    let name: String
    let choices: [(choice: Choice, name: String)]
    @Binding var chosen: Choice
    /// Within a list, which has the same ground.
    var isInList = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        let layout =
            textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(choices, id: \.choice) { choice, name in
                let isOn = choice == chosen
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { chosen = choice }
                } label: {
                    Text(name).font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout))
                        .foregroundStyle(isOn ? Color.onLake : .ink).multilineTextAlignment(.center)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 13).fill(.lake)
                                    .matchedGeometryEffect(id: "chosen", in: space)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(isInList ? Color.paper : .mist, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Something that has to be known, on Care ground.
struct CareNotice: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).foregroundStyle(.care)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.careGround, in: .rect(cornerRadius: 18))
            .padding(.top, 10)
    }
}

extension Setting where Value: Hashable {
    /// For a switch or a choice on a screen.
    func binding<Part>(_ part: WritableKeyPath<Value, Part> & Sendable) -> Binding<Part> {
        Binding { self.value[keyPath: part] } set: { self.value[keyPath: part] = $0 }
    }
}
