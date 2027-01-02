import SwiftUI
import TrailKit

/// The trails on the map, or those with a word in their name or place. In lists the map is always the filter.
struct FindView: View {
    enum Filter: String, CaseIterable {
        case two = "Under 2 hours"
        case loops = "Loops"
        case hilly = "Hilly"
        case flat = "Flat"

        /// What isn't known fits nothing.
        func shows(_ hike: Hike, for pace: PersonalPace) -> Bool {
            switch self {
            case .two: hike.walk.flatMap { pace.forecast(for: $0) }.map { $0.time < 2 * 3600 } ?? false
            case .loops: hike.walk?.isLoop ?? false
            case .hilly: [.hilly, .steep].contains(hike.hilliness)
            case .flat: hike.hilliness == .flat
            }
        }
    }

    /// What decides what there is to show.
    private struct Wish: Equatable {
        var text = ""
        var filters: Set<Filter> = []
        var sight: MapSight?
        var edition = 0
        var pace = PersonalPace.rule
        /// The words of all hikes are ready a moment after the app has opened.
        var canSearch = false
    }

    private struct Found {
        var hikes: [Nearby] = []
        /// None of them is on the map, and these are the nearest ones.
        var isElsewhere = false
        /// Those that are on the map, or nil for all of them.
        var drawn: Set<Hike.ID>?
        /// For which words.
        var text = ""
        var isReady = false
    }

    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    @Environment(\.sheetRoom) private var room
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var filters: Set<Filter> = []
    @State private var found = Found()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var chipsWidth = 0.0
    @FocusState private var isTyping: Bool

    private var word: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let routes = word.isEmpty ? [] : model.routes.filter { $0.route.name.localizedStandardContains(word) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SearchField(text: $text, isTyping: $isTyping)
                if hasChips { chips.padding(.top, 12) }
                if model.frame.asksForLocation, let issue = model.whereabouts.issue {
                    IssueText(issue: issue).padding(.top, 12)
                }
                heading.padding(.top, 18)
                // Whoever looks for a name doesn't look at this map, and the keyboard leaves little room for what is found.
                if word.isEmpty { WeatherLine(sight: model.frame.map.sight, first: found.hikes.first?.hike.mark) }
                ClosuresRead(edition: edition)
                HikerRoutesLine(word: word)
                ForEach(routes) { plan in
                    Button {
                        model.frame.open(.route(plan.id))
                    } label: {
                        RouteRow(plan: plan, edition: edition)
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(.rule).frame(height: 1)
                }
                if found.isReady, found.hikes.isEmpty, routes.isEmpty {
                    // One of the hiker's own routes can still be it.
                    if word.isEmpty || model.hasReadRoutes { nothing } else { ProgressView().padding(.top, 16) }
                }
                HikeRows(hikes: found.hikes, edition: edition)
                if !found.hikes.isEmpty { SmallMapsCredit() }
            }
            .padding(.horizontal, 18)
            .accessibilityHidden(!isOpen)
        }
        .contentMargins(.bottom, room.bar + 16, for: .scrollContent)
        .scrollPosition($scroll)
        .scrollDismissesKeyboard(.immediately)
        // Another word is another list, which begins at its top. The same list stays where it is.
        .onChange(of: word) { scroll.scrollTo(edge: .top) }
        .onChange(of: model.frame.wantsToType) { scroll.scrollTo(edge: .top) }
        .onMap(MapScene(trails: .init(only: found.drawn)))
        .task(id: isOpen ? wish : nil) { await find() }
        .task { await model.hurryRoutes() }
        .onChange(of: barText, initial: true) { model.frame.found = barText }
        .onChange(of: model.frame.wantsToType) { isTyping = true }
        // Under the keyboard there is no room for a list at half.
        .onChange(of: word.isEmpty) { if isTyping, !word.isEmpty { model.frame.sheet.settle(at: .tall) } }
        .onChange(of: isOpen) {
            guard !isOpen else { return }
            isTyping = false
            // The focus alone sometimes left the keyboard over the page that has opened.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onChange(of: isTyping) { model.frame.sheet.isTyping = isTyping }
        .onChange(of: model.frame.sheet.stop) { if model.frame.sheet.stop == .low { isTyping = false } }
        .onChange(of: model.frame.asksForLocation) {
            if model.frame.asksForLocation { model.frame.sheet.settle(at: model.frame.sheet.opening) }
        }
    }

    // MARK: Words

    private func trails(_ count: Int) -> String { "\(count.formatted()) \(count == 1 ? "trail" : "trails")" }

    private var title: String {
        guard found.isReady else { return "Trails" }
        if !found.text.isEmpty { return "\(trails(found.hikes.count)) in Michigan" }
        return found.isElsewhere ? "None on this map" : "\(trails(found.hikes.count)) on this map"
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.pageName).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("found")
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: title)
            if found.isReady, found.isElsewhere, !found.hikes.isEmpty { Text("The nearest:").foregroundStyle(.soft) }
        }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                found.text.isEmpty
                    ? "None of the trails fit that."
                    : filters.isEmpty
                        ? "No trail by that name. Try only a part of the name, or the place."
                        : "No trail by that name fits the filters."
            )
            .foregroundStyle(.ink)
            StartAnywhere(isLink: true)
        }
        .padding(.vertical, 16)
    }

    /// Under "Find a trail" in the bar.
    private var barText: String {
        guard found.isReady else { return "All of Michigan" }
        let which = Filter.allCases.filter(filters.contains).map(\.rawValue)
        if !found.text.isEmpty {
            return (["“\(found.text)”, \(found.hikes.count.formatted()) in Michigan"] + which).joined(separator: ", ")
        }
        let count = found.isElsewhere ? "None on this map" : "\(found.hikes.count.formatted()) on this map"
        return ([count] + which).joined(separator: ", ")
    }

    // MARK: Filters

    /// With the largest text they would leave no room above the keyboard for what is found. Those that are on stay.
    private var hasChips: Bool {
        !textSize.isAccessibilitySize || !filters.isEmpty || !isTyping && word.isEmpty
    }

    /// In a row, and below each other with the largest text. They stay the same buttons when the size changes: iOS 26 takes
    /// the words of new ones for cut off.
    private var chips: some View {
        let wraps = textSize.isAccessibilitySize
        let layout = wraps ? AnyLayout(Flow(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return ScrollView(.horizontal) {
            layout { allChips }
                .frame(width: wraps && chipsWidth > 36 ? chipsWidth - 36 : nil, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 1)
                .accessibilityHidden(!isOpen)
        }
        .scrollIndicators(.hidden).scrollDisabled(wraps)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { chipsWidth = $0 }
        .padding(.horizontal, -18)
    }

    @ViewBuilder private var allChips: some View {
        Button("Near me", action: goNear).buttonStyle(FilterChip())
        ForEach(Filter.allCases, id: \.self) { filter in
            let isOn = filters.contains(filter)
            Button(filter.rawValue) {
                // What it does is under the keyboard.
                isTyping = false
                if isOn { filters.remove(filter) } else { filters.insert(filter) }
            }
            .buttonStyle(FilterChip(isOn: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
        Button("All of Michigan") {
            isTyping = false
            if let area = MapArea(around: edition.hikes.compactMap(\.mark)) { model.frame.map.go(to: area) }
        }
        .buttonStyle(FilterChip())
    }

    private func goNear() {
        isTyping = false
        Task {
            if model.whereabouts.place == nil { await model.whereabouts.look(asking: true) }
            guard let bounds = MapArea.near(model.whereabouts.place, of: edition.hikes) else {
                return model.frame.asksForLocation = model.whereabouts.issue != nil
            }
            model.frame.asksForLocation = false
            model.frame.map.place = model.whereabouts.place
            model.frame.map.go(to: bounds)
        }
    }

    // MARK: Finding

    private var wish: Wish {
        // With a word it is all of Michigan, wherever the map is.
        Wish(
            text: word, filters: filters, sight: word.isEmpty ? model.frame.map.sight : nil, edition: edition.number,
            pace: model.paces.pace, canSearch: model.search != nil)
    }

    private func find() async {
        guard isOpen else { return }
        let wish = wish
        guard !wish.text.isEmpty || wish.sight != nil, wish.text.isEmpty || wish.canSearch else { return }
        let new = await Self.find(wish, among: model.nearby.hikes, in: edition, with: model.search)
        if !Task.isCancelled { found = new }
    }

    /// How many are shown when none is on the map.
    private nonisolated static let nearest = 5

    @concurrent
    private static func find(
        _ wish: Wish, among sorted: [Nearby], in edition: Edition, with search: HikeSearch?
    ) async -> Found {
        func fits(_ hike: Hike) -> Bool { wish.filters.allSatisfy { $0.shows(hike, for: wish.pace) } }
        if !wish.text.isEmpty {
            let hikes = (search?.find(wish.text, in: sorted) ?? []).filter { fits($0.hike) }
            return Found(hikes: hikes, drawn: Set(hikes.map(\.id)), text: wish.text, isReady: true)
        }
        guard let sight = wish.sight else { return Found() }
        let fitting = wish.filters.isEmpty ? edition.hikes : edition.hikes.filter(fits)
        let middle = sight.view.middle
        let here = sight.trails(of: edition)
        // By how far it is on the map, which is what the hiker sees. Of one whose mark is somewhere else, it is its line.
        let byDistance = fitting.compactMap { hike in
            hike.mark.map { mark in
                let (offset, isSeen) = (sight.view.offset(to: mark), here.contains(hike.id))
                let away = isSeen && !sight.shows(mark) ? sight.away(hike.lines) : hypot(offset.x, offset.y)
                return (hike: hike, away: away, isSeen: isSeen, mark: mark)
            }
        }.sorted { ($0.away, $0.hike.id) < ($1.away, $1.hike.id) }
        let seen = byDistance.filter(\.isSeen)
        let shown = seen.isEmpty ? Array(byDistance.prefix(nearest)) : seen
        return Found(
            hikes: shown.map { Nearby(hike: $0.hike, away: middle.distance(to: $0.mark)) }, isElsewhere: seen.isEmpty,
            drawn: wish.filters.isEmpty ? nil : Set(fitting.map(\.id)), isReady: true)
    }
}

extension MapArea {
    /// The hiker and the trails around them. Nil when nobody knows where that is.
    static func near(_ place: Coordinate?, of hikes: [Hike]) -> MapArea? {
        guard let place else { return nil }
        let nearest = hikes.compactMap(\.mark).map { ($0, place.distance(to: $0)) }.sorted { $0.1 < $1.1 }.prefix(12)
        // Far from all of them it is the place that was asked for.
        return MapArea(around: [place] + nearest.filter { $0.1 < 100_000 }.map(\.0))
    }
}

private struct SearchField: View {
    @Binding var text: String
    @FocusState.Binding var isTyping: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image("find").resizable().frame(width: 22, height: 22).foregroundStyle(.soft).accessibilityHidden(true)
            TextField("Name or place", text: $text, prompt: Text(verbatim: ""))
                .background(alignment: .leading) {
                    // The prompt of a field is cut short with large text, and this one gets smaller.
                    if text.isEmpty {
                        Text("Name or place").foregroundStyle(.soft).lineLimit(1).minimumScaleFactor(0.4)
                            .accessibilityHidden(true)
                    }
                }
                .font(.custom("NationalPark-Bold", size: 18, relativeTo: .body)).foregroundStyle(.ink)
                .focused($isTyping).submitLabel(.search).autocorrectionDisabled()
                .accessibilityLabel("Name or place").accessibilityIdentifier("search")
            if !text.isEmpty {
                Button {
                    text = ""
                    isTyping = true
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.soft)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 50)
        .background(.mist, in: .rect(cornerRadius: 25))
        .overlay { RoundedRectangle(cornerRadius: 25).strokeBorder(.lake, lineWidth: isTyping ? 2 : 0) }
        .contentShape(.rect(cornerRadius: 25))
        .onTapGesture { isTyping = true }
    }
}

private struct FilterChip: ButtonStyle {
    var isOn = false
    @Environment(\.dynamicTypeSize) private var textSize

    func makeBody(configuration: Configuration) -> some View {
        // With the largest text "All of Michigan" is wider than the smallest iPhone.
        ViewThatFits(in: .horizontal) {
            configuration.label.lineLimit(1).fixedSize()
            configuration.label.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout))
        .padding(.horizontal, 15).padding(.vertical, textSize.isAccessibilitySize ? 4 : 0).frame(minHeight: 44)
        .foregroundStyle(isOn ? Color.onLake : .ink)
        .background(isOn ? Color.lake : .clear, in: .rect(cornerRadius: 30))
        .overlay {
            RoundedRectangle(cornerRadius: 30).strokeBorder(isOn ? Color.lake : .soft.opacity(0.55), lineWidth: 1.5)
        }
        .contentShape(.rect(cornerRadius: 30))
        .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// When the closures were read, and what to do when that is long ago. For all trails at once, so that a list needn't say it
/// on every row.
struct ClosuresRead: View {
    let edition: Edition

    var body: some View {
        if edition.closureAge(at: .now).isOld {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    MarkSign(mark: "!", color: .care)
                    Text("Closures are old").font(.heading).foregroundStyle(.care)
                }
                Text(
                    "Last read on \(Units.day(edition.closuresRead)). Trails may have closed since. \(NoticeText.getNew)"
                )
                .foregroundStyle(.ink)
                LookAgain()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.careGround, in: .rect(cornerRadius: 18))
            .padding(.top, 12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("old-closures")
        } else {
            Text("Closures read on \(Units.day(edition.closuresRead))").foregroundStyle(.soft)
        }
    }
}

/// Looks for newer trails and closures now, and says what went wrong.
struct LookAgain: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.look {
        case .failed(let reason): Text(reason).fontWeight(.semibold).foregroundStyle(.ink)
        case .isNewest: Text("These are the newest there are.").foregroundStyle(.ink)
        case .idle, .looking: EmptyView()
        }
        Button(model.look == .looking ? "Looking" : "Look for new ones") { Task { await model.update() } }
            .buttonStyle(ChipButton()).disabled(model.look == .looking)
    }
}

/// Trails with their small maps, which open the trail.
struct HikeRows: View {
    /// How many maps are drawn before their rows are there. A screen has six.
    private static let ahead = 10

    let hikes: [Nearby]
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ForEach(hikes) { near in row(near).onAppear { drawAhead(after: near.id) } }
    }

    private func row(_ near: Nearby) -> some View {
        VStack(spacing: 0) {
            Button {
                model.frame.open(.hike(near.id))
            } label: {
                HikeRow(hike: near.hike, edition: edition)
            }
            .buttonStyle(.plain)
            Rectangle().fill(.rule).frame(height: 1)
        }
    }

    private func drawAhead(after id: Hike.ID) {
        guard !textSize.isAccessibilitySize, let index = hikes.firstIndex(where: { $0.id == id }) else { return }
        SmallMaps.shared.drawAhead(
            hikes[min(index + 1, hikes.count)..<min(index + 1 + Self.ahead, hikes.count)].map { near in
                let subject = SmallMaps.Subject.hike(near.hike)
                return SmallMaps.Request(
                    subject: subject, ground: model.maps.ground(for: subject.regions, in: edition),
                    edition: edition.number, size: SmallMaps.row, scale: scale, dark: colorScheme == .dark)
            })
    }
}

private struct HikeRow: View {
    let hike: Hike
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        HStack(spacing: 14) {
            if !isLarge {
                SmallMap(subject: .hike(hike), edition: edition)
                    .frame(width: SmallMaps.row.width, height: SmallMaps.row.height)
                    .clipShape(.rect(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 3) {
                // The parts of a long trail differ only at the end of their names.
                Text(hike.name).font(.heading).foregroundStyle(.ink).lineLimit(isLarge ? nil : 3)
                Text(hike.lengthLine(for: model.paces.pace)).fontWeight(.semibold).foregroundStyle(.ink)
                if let kind = hike.kindLine { Text(kind).foregroundStyle(.soft) }
                Text(hike.place).foregroundStyle(.soft).lineLimit(isLarge ? nil : 2)
                NoticeFlag(notice: NoticeText(hike))
                if hike.mayBePrivate != nil { LandFlag() }
            }
            .font(.callout).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The word and sign for a closure, as in a list.
struct NoticeFlag: View {
    let notice: NoticeText

    var body: some View {
        // Nearly every trail would say that closures are unknown. Then nobody would read it, so its page does.
        if let brief = notice.brief, notice.mark != "?" {
            HStack(spacing: 6) {
                NoticeSign(notice: notice)
                Text(brief).fontWeight(.bold).foregroundStyle(notice.color)
            }
        }
    }
}

/// What is closed, right under the name of a hike or route.
struct NoticeBlock: View {
    let notice: NoticeText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                NoticeSign(notice: notice)
                Text(notice.title).font(.heading).foregroundStyle(notice.color)
            }
            Text(notice.text).foregroundStyle(.ink)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(notice.ground, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notice")
    }
}

/// In a list, for a trail on land that may be private.
struct LandFlag: View {
    var body: some View {
        HStack(spacing: 6) {
            MarkSign(mark: "?", color: .care)
            Text(LandText.title).fontWeight(.bold).foregroundStyle(.care)
        }
    }
}

/// The same on the page of a trail or route, under what is closed.
struct LandBlock: View {
    let land: LandText

    var body: some View { UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land") }
}

/// Something that nobody knows for sure, and that the hiker has to look at.
struct UnsureBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                MarkSign(mark: "?", color: .care)
                Text(title).font(.heading).foregroundStyle(.care)
            }
            Text(text).foregroundStyle(.ink)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.careGround, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct NoticeSign: View {
    let notice: NoticeText
    @ScaledMetric private var size = 20

    var body: some View {
        if let mark = notice.mark {
            MarkSign(mark: mark, color: notice.color)
        } else if notice.tone == .stop {
            Sign.closed.image.frame(width: size + 2, height: size + 2).foregroundStyle(notice.color)
        }
    }
}

/// "!" or "?" on a colored square.
struct MarkSign: View {
    let mark: String
    let color: Color
    @ScaledMetric private var size = 20

    var body: some View {
        Text(mark)
            .font(.custom("NationalPark-ExtraBold", size: 14, relativeTo: .body)).foregroundStyle(.paper)
            .frame(width: size, height: size)
            .background(color, in: .rect(cornerRadius: 6))
            .accessibilityHidden(true)
    }
}

extension NoticeText {
    var color: Color {
        switch tone {
        case .stop: .stop
        case .care: .care
        case .quiet: .ink
        }
    }

    var ground: Color {
        switch tone {
        case .stop: .stopGround
        case .care: .careGround
        case .quiet: .mist
        }
    }
}

/// What the hiker has to change before the app can find them.
struct IssueText: View {
    let issue: HikeSession.Issue

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(issue.text).foregroundStyle(.ink)
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings).font(.heading).foregroundStyle(.lake)
                    .frame(minHeight: 44)
            }
        }
    }
}

struct SmallMapsCredit: View {
    var body: some View {
        Text("Maps © OpenStreetMap contributors").font(.caption).foregroundStyle(.soft).padding(.vertical, 20)
    }
}
