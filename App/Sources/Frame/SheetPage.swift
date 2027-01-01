import SwiftUI

/// What a screen has to know about the sheet it is on. It doesn't change while the sheet moves.
struct SheetRoom: Equatable {
    var height = 0.0
    /// The screen is as high as the sheet at its tallest, also while less of it is in sight.
    var isWhole = true
    /// Under the home indicator.
    var home = 0.0
    /// The upper edge of the bar, from the bottom of the screen. 0 without one.
    var bar = 0.0
}

extension EnvironmentValues {
    @Entry var sheetRoom = SheetRoom()
}

/// A screen on the sheet: content that scrolls once the sheet is at its tallest, and buttons that stay at the bottom of
/// the screen. `lead` is what is in sight with the sheet at its lowest, together with the buttons.
struct SheetPage<Lead: View, Content: View, Buttons: View>: View {
    /// The buttons are there from the start, or come later.
    var hasButtons = true
    @ViewBuilder var lead: Lead
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons
    @Environment(AppModel.self) private var model
    @Environment(\.sheetRoom) private var room
    @Environment(\.isOpen) private var isOpen
    @State private var leadHeight = 0.0
    @State private var buttonsHeight = 0.0

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    lead.frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { leadHeight = $0 }
                    content
                }
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                // What scrolls has to be hidden from within.
                .accessibilityHidden(!isOpen)
            }
            .contentMargins(
                .bottom, max(showsButtons ? buttonsHeight : 0, room.home, room.bar) + 16, for: .scrollContent
            )
            .frame(height: max(room.height, 0))
            .modifier(GoesToItsTop(frame: model.frame))
            if showsButtons {
                // Like what scrolls. Or those of the page under this one could still be reached.
                Dock { buttons.accessibilityHidden(!isOpen) }
                    .padding(.bottom, max(room.home - 12, 0))
                    .background(alignment: .top) { Color.paper.frame(height: 400).padding(.top, 30) }
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { buttonsHeight = $0 }
                    .modifier(StaysDown(sheet: model.frame.sheet, isWhole: room.isWhole))
                    .transition(.offset(y: buttonsHeight + 40))
            }
        }
        .onChange(of: low, initial: true) {
            if let low { (model.frame.lowPage, model.frame.lowDock) = (low, buttonsHeight) }
        }
    }

    /// During a hike a tap on the map leaves only the numbers. Buttons that are only moved away or hidden could still be
    /// reached with VoiceOver.
    private var showsButtons: Bool {
        hasButtons && Buttons.self != EmptyView.self && !(model.frame.isHiking && model.frame.isPutAway)
    }

    /// Nil until all of it is measured: SwiftUI passes on only the first of two changes in the same moment.
    private var low: Double? {
        guard isOpen, leadHeight > 0, !showsButtons || buttonsHeight > 0 else { return nil }
        return leadHeight + (showsButtons || hasButtons ? buttonsHeight : max(room.home, 12)) + 20
    }
}

extension SheetPage where Buttons == EmptyView {
    init(@ViewBuilder lead: () -> Lead, @ViewBuilder content: () -> Content) {
        self.init(lead: lead, content: content, buttons: { EmptyView() })
    }
}

/// With the sheet at its lowest the top of the page is all there is room for, wherever it was scrolled to.
private struct GoesToItsTop: ViewModifier {
    let frame: Frame
    @Environment(\.isOpen) private var isOpen
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onChange(of: frame.sheet.stop == .low) { if isOpen, $1 { position.scrollTo(edge: .top) } }
            .onChange(of: frame.wantsTop) { if isOpen { position.scrollTo(edge: .top) } }
    }
}

/// Keeps the buttons at the bottom of the screen while the sheet they are on moves.
private struct StaysDown: ViewModifier {
    let sheet: SheetModel
    let isWhole: Bool

    func body(content: Content) -> some View { content.offset(y: isWhole ? sheet.height - sheet.heights.tall : 0) }
}

/// The name of a page and its close button, the X in the upper right corner. Next to it is what else can be done with all of
/// the page, such as sharing it.
struct PageTitle<More: View>: View {
    let title: String
    var text: String?
    /// Settings go back to where they came from, and are read as one thing.
    var isUnder = false
    @ViewBuilder var more: More
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if textSize.isAccessibilitySize, More.self != EmptyView.self {
                // Next to so many buttons a large word would be cut in pieces.
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    buttons
                }
                name.accessibilitySortPriority(1)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    if isUnder { close("chevron.backward", "Back to Settings").padding(.trailing, 8) }
                    name
                    HStack(spacing: 0) { buttons }
                }
            }
            if let text { Text(text).foregroundStyle(.soft) }
        }
        .accessibilityElement(children: .contain)
        .padding(.top, 2)
    }

    private var name: some View {
        Text(title).font(.pageName).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        more
        if !isUnder { close("xmark", "Close") }
    }

    private func close(_ sign: String, _ label: String) -> some View {
        // The sign is hidden, or iOS 26 finds it instead of the button once another page was on top of this one.
        Button {
            model.frame.close()
        } label: {
            Image(systemName: sign).accessibilityHidden(true)
        }
        .buttonStyle(CircleButton()).accessibilityLabel(label)
    }
}

extension PageTitle where More == EmptyView {
    init(title: String, text: String? = nil, isUnder: Bool = false) {
        self.init(title: title, text: text, isUnder: isUnder) { EmptyView() }
    }
}

/// 40 points on a target of 44.
struct CircleButton: ButtonStyle {
    var hasGround = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold)).foregroundStyle(hasGround ? Color.ink : .lake)
            .frame(width: 40, height: 40)
            .background { if hasGround { Circle().fill(.mist) } }
            .frame(width: 44, height: 44).contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
