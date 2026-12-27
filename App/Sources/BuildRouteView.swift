import SwiftUI
import TrailKit

/// What a hiker begins to build: on the trails of a hike, anywhere, or from a route there is already.
struct RouteDraft: Identifiable {
    let id = UUID()
    /// The hike to show first. Nil shows the area.
    var hike: Hike?
    /// The route to change.
    var plan: RoutePlan?
    /// `plan` is saved already, so the changed one takes its place.
    var isSaved = false
}

extension View {
    /// Shows the screen to build a route on.
    func buildsRoute(_ draft: Binding<RouteDraft?>) -> some View {
        modifier(BuildsRoute(draft: draft))
    }
}

private struct BuildsRoute: ViewModifier {
    @Binding var draft: RouteDraft?
    @Environment(AppModel.self) private var model
    @State private var saved: Route.ID?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $draft) {
            if let saved { model.show(.route(saved)) }
            saved = nil
        } content: {
            BuildRouteView(draft: $0, saved: $saved)
        }
    }
}

/// Tap where to go, and the route follows the trails. Or the same from a list, without the map.
struct BuildRouteView: View {
    let draft: RouteDraft
    @Binding var saved: Route.ID?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @State private var builder: RouteBuilder?
    @State private var refusal: RouteBuilder.Refusal?
    /// Nil until the hiker has chosen: then it is the list with VoiceOver, and else the map.
    @State private var listChosen: Bool?
    @State private var isFar = false
    @State private var asksForName = false
    @State private var asksToLeave = false
    @State private var name = ""
    /// How often something was added or taken back, to tell a changed route from the one it began with.
    @State private var changes = 0

    private var showsList: Bool { listChosen ?? hasVoiceOver }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                if let builder {
                    VStack(spacing: 0) {
                        if showsList {
                            RouteList(builder: builder, hike: draft.hike, begin: begin, take: take)
                        } else {
                            map(builder)
                        }
                        panel(builder)
                            .frame(
                                maxHeight: space.size.height
                                    * (!textSize.isAccessibilitySize ? 0.6 : showsList ? 0.4 : 0.55)
                            )
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(.paper)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let builder, builder.isRoute {
                    Dock { Button("Save route") { askForName(builder) }.buttonStyle(.main) }
                }
            }
            .navigationTitle(draft.isSaved ? "Change the route" : "Build a route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if changes > 0, builder?.isRoute == true { asksToLeave = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(showsList ? "Map" : "List") { listChosen = !showsList }
                }
            }
        }
        .tint(.lake)
        .task(id: model.network == nil) { begin() }
        .onChange(of: changes) { tell() }
        .onChange(of: refusal) { tell() }
        .sheet(isPresented: $asksForName) { nameSheet }
        .sheet(isPresented: $asksToLeave) {
            AskSheet(title: "Leave without saving?", texts: ["This route isn’t saved yet."]) {
                Button("Keep building") { asksToLeave = false }.buttonStyle(.main)
                Button("Leave") {
                    asksToLeave = false
                    dismiss()
                }
                .buttonStyle(OutlineButton(color: .stop))
            }
        }
        .interactiveDismissDisabled()
    }

    private func begin() {
        guard builder == nil, let network = model.network else { return }
        builder = draft.plan.map { RouteBuilder(network: network, changing: $0) } ?? RouteBuilder(network: network)
    }

    // MARK: Map

    private func map(_ builder: RouteBuilder) -> some View {
        BuildMap(
            builder: builder, pack: builder.network.hikes, folder: packToShow, hike: draft.hike, plan: draft.plan,
            place: model.whereabouts.place, isFar: $isFar
        ) { place, reach in
            change { $0.add(place, within: reach) }
        }
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map to build a route on. The list does the same without the map.")
        .accessibilityIdentifier("build-map")
    }

    private var packToShow: OfflinePack? {
        if case .ready(let pack) = model.state { pack } else { nil }
    }

    // MARK: What it is so far

    private func panel(_ builder: RouteBuilder) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let refusal {
                    RefusalView(text: RefusalText(refusal))
                } else if !builder.isRoute, !showsList {
                    hint(builder)
                }
                if builder.isRoute {
                    let route = Route(name: "", savedAt: 0, line: builder.line)
                    RouteFigures(route: route)
                }
                if !builder.isEmpty { steps(builder) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(.paper)
        .overlay(alignment: .top) { Rectangle().fill(.rule).frame(height: 1) }
    }

    private func hint(_ builder: RouteBuilder) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(isFar ? "Where do you want to hike?" : builder.isEmpty ? "Where do you start?" : "Where to?")
                .font(.figure).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            Text(
                isFar
                    ? "Tap a trail to look closer."
                    : builder.isEmpty
                        ? "Tap a trail. Then tap where you want to go, and the route follows the trails."
                        : "Tap a trail or a junction. The route takes the shortest way there."
            )
            .foregroundStyle(.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hint")
    }

    private func steps(_ builder: RouteBuilder) -> some View {
        Flow(spacing: 8) {
            if let length = builder.lengthOfLoop {
                step("Loop, \(Units.long(length))") { $0.closeLoop() }
            }
            if let length = builder.lengthThereAndBack {
                step("There and back, \(Units.long(length))") { $0.goBack() }
            }
            step("Undo") { $0.undo() }
            if builder.isRoute { step("Start over") { $0.startOver() } }
        }
    }

    private func step(_ name: String, _ act: @escaping (inout RouteBuilder) -> Void) -> some View {
        Button(name) {
            change {
                act(&$0)
                return nil
            }
        }
        .buttonStyle(ChipButton())
    }

    // MARK: Changing it

    private func change(_ act: (inout RouteBuilder) -> RouteBuilder.Refusal?) {
        guard var now = builder else { return }
        refusal = act(&now)
        guard refusal == nil else { return UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        builder = now
        changes += 1
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func begin(at start: RouteBuilder.Start) {
        change {
            $0.begin(at: start)
            return nil
        }
    }

    private func take(_ choice: RouteBuilder.Choice) {
        change {
            $0.take(choice)
            return choice.refusal
        }
    }

    /// What has just changed, for someone who can't see it.
    private func tell() {
        let words: String
        if let refusal {
            let text = RefusalText(refusal)
            words = "\(text.title). \(text.text)"
        } else if let builder, builder.isRoute {
            words = "\(Units.long(builder.length)) so far"
        } else {
            words = builder?.isEmpty == false ? "The route starts here" : "No route yet"
        }
        AccessibilityNotification.Announcement(words).post()
    }

    // MARK: Saving

    private func askForName(_ builder: RouteBuilder) {
        // A route from a file has its name too.
        name = draft.plan?.route.name ?? model.suggestedName(for: builder.line, on: builder.hikes.first)
        asksForName = true
    }

    private var nameSheet: some View {
        NameSheet(title: "Name your route", name: $name) {
            guard let builder else { return }
            let old = draft.isSaved ? draft.plan?.route : nil
            let route = Route(
                id: old?.id ?? UUID(), name: name, savedAt: old?.savedAt ?? Date.now.timeIntervalSince1970,
                line: builder.line)
            asksForName = false
            Task {
                guard await model.save(route) else { return }
                saved = route.id
                dismiss()
            }
        }
    }
}

/// Asks what to call a route.
struct NameSheet: View {
    let title: String
    @Binding var name: String
    let save: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        AskSheet(title: title, texts: []) {
            HStack(spacing: 0) {
                TextField("Name", text: $name)
                    .font(.button).foregroundStyle(.ink).focused($isTyping).submitLabel(.done)
                    .padding(.leading, 14).frame(minHeight: 56)
                    .accessibilityIdentifier("route-name")
                if !name.isEmpty {
                    Button {
                        name = ""
                        isTyping = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.soft)
                            .frame(minWidth: 48, minHeight: 56)
                            .padding(.trailing, 4).contentShape(.rect)
                    }
                    .accessibilityLabel("Clear the name")
                }
            }
            .background(.mist, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.soft, lineWidth: 1.5) }
            Button("Save", action: save).buttonStyle(.main).disabled(Route.clean(name).isEmpty)
        }
    }
}

/// How far a route is and how long it takes.
struct RouteFigures: View {
    let route: Route
    /// Nobody can say how long it takes where there is no trail we know.
    var hasTime = true

    var body: some View {
        Figures {
            Figure(value: Units.long(route.length), name: route.shape.text)
            if hasTime, let hours = route.hours {
                Figure(value: Units.duration(hours: hours), name: "about, on level ground")
            } else if hasTime {
                Figure(value: "Over a day", name: "of walking")
            }
        }
        .accessibilityIdentifier("route-figures")
    }
}

struct RefusalView: View {
    let text: RefusalText

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                if text.isClosed { Sign.closed.image.frame(width: 22, height: 22).foregroundStyle(.stop) }
                Text(text.title).font(.heading).foregroundStyle(text.isClosed ? .stop : .care)
            }
            Text(text.text).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(text.isClosed ? .stopGround : .careGround, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("refusal")
    }
}

// MARK: The list

/// The same as on the map, one junction after the other, for those who can't see or tap it.
private struct RouteList: View {
    let builder: RouteBuilder
    let begin: (RouteBuilder.Start) -> Void
    let take: (RouteBuilder.Choice) -> Void
    @State private var hike: Hike?
    @Environment(AppModel.self) private var model

    init(
        builder: RouteBuilder, hike: Hike?, begin: @escaping (RouteBuilder.Start) -> Void,
        take: @escaping (RouteBuilder.Choice) -> Void
    ) {
        (self.builder, self.begin, self.take) = (builder, begin, take)
        _hike = State(initialValue: hike)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !builder.isEmpty {
                    heading("Where to?")
                    let choices = builder.choices
                    ForEach(choices.filter { !$0.isBack } + choices.filter(\.isBack)) { choice in
                        row(ChoiceText(choice, of: builder.hikes.count)) { take(choice) }
                            .disabled(choice.refusal != nil)
                    }
                } else if let hike {
                    heading("Where do you start?")
                    let starts = builder.starts(on: hike)
                    if starts.isEmpty { Text("We know no place to start here.").foregroundStyle(.ink) }
                    ForEach(starts) { start in
                        row(ChoiceText(start, of: hike, number: starts.firstIndex(of: start).map { $0 + 1 } ?? 1)) {
                            begin(start)
                        }
                    }
                    Button("Another hike") { self.hike = nil }.buttonStyle(.quiet)
                } else {
                    heading("Where do you want to hike?")
                    let hikes = builder.network.hikes.filter(\.givesDirections).sorted(from: model.whereabouts.place)
                    ForEach(hikes) { near in
                        row(ChoiceText(title: near.hike.name, text: near.hike.place)) { hike = near.hike }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .accessibilityIdentifier("route-list")
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.figure).foregroundStyle(.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
    }

    private func row(_ text: ChoiceText, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        if text.isClosed { Sign.closed.image.frame(width: 22, height: 22).foregroundStyle(.stop) }
                        Text(text.title).font(.heading).foregroundStyle(text.isClosed ? .stop : .lake)
                    }
                    Text(text.text).foregroundStyle(.ink)
                }
                .padding(.vertical, 12).frame(minHeight: 60)
                Rectangle().fill(.rule).frame(height: 1)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Small things

/// One of several small steps, such as "Undo".
struct ChipButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout)).foregroundStyle(.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.soft, lineWidth: 1.5) }
            .contentShape(.rect(cornerRadius: 24))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Next to each other as far as there is room, and then on the next line.
struct Flow: Layout {
    var spacing: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(
            width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, in: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: .init(place.size))
        }
    }

    private func arrange(_ views: Subviews, in width: Double) -> [CGRect] {
        var (x, y, high) = (0.0, 0.0, 0.0)
        return views.map { view in
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, high) = (0, y + high + spacing, 0) }
            defer { (x, high) = (x + size.width + spacing, max(high, size.height)) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
