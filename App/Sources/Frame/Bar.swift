import SwiftUI

/// Find, Plan and Hikes at the bottom. With the sheet down on Find its first part is the search.
struct Bar: View {
    static let height = 68.0
    /// From the edges of the screen, and from the row over it.
    static let edge = 12.0
    /// From the bottom of the screen to a finger that pulls the sheet up from here.
    static let reach = 60.0

    let tab: Frame.Tab
    /// The sheet is down, so that only the bar is there.
    let isLow: Bool
    /// What Find has on the map, such as "23 on this map".
    let found: String
    let go: (Frame.Tab) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ground

    private var isSearch: Bool { tab == .find && isLow }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Frame.Tab.allCases, id: \.self) { part($0) }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background {
            Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(Color.paper.opacity(0.72)) }
                .overlay { Capsule().strokeBorder(.ink.opacity(0.16), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.2), radius: 9, y: 4)
        }
        .overlay(alignment: .top) {
            Capsule().fill(.ink.opacity(0.28)).frame(width: 36, height: 4).padding(.top, 5).opacity(isLow ? 1 : 0)
                .accessibilityHidden(true)
        }
        // The words would not fit in one row. They are read out, and large ones show while a finger rests on them.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: tab)
        .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: isLow)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bar")
    }

    private func part(_ part: Frame.Tab) -> some View {
        let isOn = tab == part
        return Button {
            go(part)
        } label: {
            Group {
                if part == .find, isSearch {
                    HStack(spacing: 14) {
                        sign(part)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Find a trail").font(.custom("NationalPark-Bold", size: 18, relativeTo: .headline))
                                .foregroundStyle(.ink)
                            Text(found).font(.system(size: 13)).foregroundStyle(.soft)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 18)
                } else {
                    VStack(spacing: 1) {
                        sign(part)
                        Text(part.name).font(.custom("NationalPark-Bold", size: 13, relativeTo: .caption)).lineLimit(1)
                    }
                }
            }
            .foregroundStyle(isOn ? Color.lake : .soft)
            .frame(maxWidth: isSearch && part != .find ? 68 : .infinity).frame(height: 50)
            .background {
                if isOn {
                    Capsule().fill(isSearch ? Color.ink.opacity(0.06) : .lake.opacity(0.1))
                        .matchedGeometryEffect(id: "ground", in: ground)
                }
            }
            .contentShape(.rect.inset(by: -9))
        }
        .buttonStyle(WordsButton())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part == .find && isSearch ? "Find a trail, \(found)" : part.name)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("tab-\(part)")
        .accessibilityShowsLargeContentViewer {
            Image(part.sign)
            Text(part.name)
        }
    }

    private func sign(_ part: Frame.Tab) -> some View {
        Image(part.sign).resizable().frame(width: 25, height: 25)
    }
}

extension Frame.Tab {
    var name: String {
        switch self {
        case .find: "Find"
        case .plan: "Plan"
        case .hikes: "Hikes"
        }
    }

    var sign: String {
        switch self {
        case .find: "find"
        case .plan: "plan"
        case .hikes: "hikes"
        }
    }
}
