import SwiftUI
import TrailKit

/// What can be opened from the list.
private enum Step: Hashable {
    case hike(Hike.ID), route(Route.ID), favorites, routes, regions, region(Region.ID), place(Region.ID, TrailPlace.ID),
        map, about
}

/// The favorites, the trails near the hiker, and the way to all others by region. At a trailhead one tap starts a hike.
struct StartView: View {
    /// As many as someone looks through on a wrist. All that begin right here are always shown.
    private static let most = 12
    /// So that the rest of the list isn't far below them.
    private static let mostFavorites = 5

    let edition: Edition
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var list: NearbyList
    /// As the iPhone last sent them, but nothing moves under the finger.
    @State private var own: OwnList
    /// Which list that is.
    @State private var word: OwnWord?
    @State private var path: [Step] = []
    /// How much of the list is in sight to begin with, and how high its first rows are.
    @State private var firstView: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    @State private var startHeight: CGFloat = 0

    init(edition: Edition, nearby: WatchModel.Order, own: OwnList, word: OwnWord?) {
        self.edition = edition
        _list = State(initialValue: NearbyList(nearby.hikes, from: nearby.place))
        _own = State(initialValue: own)
        _word = State(initialValue: word)
    }

    var body: some View {
        let whereabouts = model.whereabouts
        let near = Array(list.hikes.prefix(max(Self.most, list.hikes.prefix { $0.isThere }.count)))
        let here = near.first.flatMap { $0.isThere ? $0 : nil }
        // Not once more what is on top already.
        let favorites = own.shown(in: edition).filter { $0 != here.map { .trail($0.id) } }
        NavigationStack(path: $path) {
            List {
                // What comes next begins below the first view, and isn't cut by its edge.
                if let here { hereCard(here).frame(minHeight: firstView, alignment: .top) }
                NavigationLink(value: Step.map) { MapRow() }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("open-map")
                if !favorites.isEmpty {
                    Heading("Favorites", room: here == nil ? room(under: [mapHeight]) : nil)
                    FavoriteRows(favorites: Array(favorites.prefix(Self.mostFavorites)), own: own, edition: edition)
                    if favorites.count > Self.mostFavorites {
                        NavigationLink(value: Step.favorites) {
                            CountRow(name: "All favorites", count: own.shown(in: edition).count, of: nil)
                        }
                    }
                }
                // Those with a star are above.
                if !own.otherRoutes.isEmpty {
                    NavigationLink(value: Step.routes) {
                        CountRow(name: own.otherRoutesName, count: own.otherRoutes.count, of: "route")
                    }
                    .accessibilityIdentifier("your-routes")
                }
                // Without a trail the watch warns of closed parts too.
                if model.hasLeftNewerAside, here == nil { notOpened }
                startAnywhere
                Heading(
                    near.isEmpty ? "Trails" : here == nil ? "Trails near you" : "Other trails",
                    room: here == nil && favorites.isEmpty && own.otherRoutes.isEmpty && !model.hasLeftNewerAside
                        ? room(under: [mapHeight, startHeight]) : nil)
                if !model.hasLeftNewerAside, edition.closureAge(at: .now).isOld {
                    OldClosures(read: edition.closuresRead, isStuck: false).listRowBackground(OldClosures.ground)
                }
                if near.isEmpty { locationRow(whereabouts) }
                if model.sender.waiting > 0 {
                    Text(
                        model.sender.waiting == 1
                            ? "1 finished hike goes to your iPhone once that is near."
                            : "\(model.sender.waiting) finished hikes go to your iPhone once that is near."
                    )
                    .font(.words).foregroundStyle(.soft).listRowBackground(Color.clear)
                }
                ForEach(near.dropFirst(here == nil ? 0 : 1)) { near in
                    NavigationLink(value: Step.hike(near.id)) { HikeRow(hike: near.hike, whereText: near.whereText) }
                }
                if near.isEmpty {
                    RegionRows(edition: edition)
                } else {
                    NavigationLink(value: Step.regions) {
                        CountRow(name: "All of Michigan", count: edition.hikes.count)
                    }
                }
                NavigationLink("About the data", value: Step.about).font(.words)
            }
            .modifier(KeepsStill(list: $list, own: $own, word: $word, edition: edition.number))
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.bottom }) { firstView = $0 }
            .background { firstRows }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .hike(let id): HikeView(id: id, edition: edition)
                case .route(let id): RouteView(id: id, edition: edition)
                case .favorites:
                    List {
                        Heading("Favorites")
                        FavoriteRows(
                            favorites: model.own.list.shown(in: edition), own: model.own.list, edition: edition)
                    }
                case .routes:
                    List {
                        Heading(model.own.list.otherRoutesName)
                        ForEach(model.own.list.otherRoutes) { route in
                            NavigationLink(value: Step.route(route.id)) { RouteRow(route: route, edition: edition) }
                        }
                    }
                case .regions:
                    List {
                        Heading("All of Michigan")
                        RegionRows(edition: edition)
                    }
                case .region(let id): RegionView(region: id, edition: edition)
                case .place(let region, let id): PlaceView(region: region, place: id)
                case .map: MapPage(edition: edition) { path.append(.hike($0)) }
                case .about: AboutView(edition: edition)
                }
            }
        }
        .task(id: phase) { if phase == .active { await whereabouts.keepLooking() } }
        .task(id: whereabouts.place) { await model.sortTrails() }
    }

    /// The first rows once more, only to know how high they are. A row of the list must never measure itself: the list makes
    /// it anew at its edge, lays itself out because of the new height, and so on without end.
    private var firstRows: some View {
        VStack(spacing: 0) {
            MapRow().fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { mapHeight = $0 }
            startWords.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { startHeight = $0 }
        }
        .padding(.horizontal, 10).hidden().accessibilityHidden(true)
    }

    /// What is left of the first view under these rows.
    private func room(under rows: [CGFloat]) -> CGFloat? {
        guard firstView > 0, !rows.contains(0) else { return nil }
        let gap = WatchScreen(size: WKInterfaceDevice.current().screenBounds.size).between(4, 8.5)
        return firstView - rows.reduce(0) { $0 + $1 + gap }
    }

    private func hereCard(_ near: Nearby) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Without the place, so that the button is in sight.
            NavigationLink(value: Step.hike(near.id)) {
                HikeRow(hike: near.hike, whereText: near.awayText, isLarge: true)
            }
            .buttonStyle(.plain)
            // Whoever starts right here has to have seen it.
            if model.hasLeftNewerAside { notOpened }
            if near.hike.access.status != .closed { StartButton(hike: near.hike) }
        }
        .padding(.vertical, 6)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
    }

    /// Newer ones have stopped the app. Above everything that starts a hike, with the day of the closures there are.
    @ViewBuilder private var notOpened: some View {
        if edition.closureAge(at: .now).isOld {
            OldClosures(read: edition.closuresRead, isStuck: true)
                .padding(.horizontal, 10).background(OldClosures.ground).listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } else {
            Text("\(NoticeText.notOpened) These closures were read on \(Units.day(edition.closuresRead)).")
                .font(.words).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("not-opened")
        }
    }

    /// Right where the hiker is, without a trail.
    private var startAnywhere: some View {
        Button {
            model.startWithoutTrail()
        } label: {
            startWords
        }
        .disabled(model.starting != nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("start-anywhere")
    }

    private var startWords: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.starting == Hike.ownWay ? "Finding you" : "Start a hike").font(.heading).foregroundStyle(.lake)
            Text("No trail needed").font(.words).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder private func locationRow(_ whereabouts: Whereabouts) -> some View {
        if let issue = whereabouts.issue {
            Text(issue.text).font(.words).foregroundStyle(.care).listRowBackground(Color.clear)
        } else {
            Button(whereabouts.isLooking ? "Finding you" : "Show the nearest first") {
                Task { await whereabouts.look(asking: true) }
            }
            .font(.heading).foregroundStyle(.lake)
            .disabled(whereabouts.isLooking)
        }
    }
}

/// Shows a new order of the trails only when it moves nothing under the finger (`NearbyList`), and tells the model what is really on
/// the screen: something new can wait here for long.
private struct KeepsStill: ViewModifier {
    /// What decides whether there is something new to show.
    private struct Version: Equatable {
        var edition: Int
        var place: Coordinate?
    }

    @Binding var list: NearbyList
    @Binding var own: OwnList
    @Binding var word: OwnWord?
    /// The edition in use.
    let inUse: Int
    /// The edition the list has shown first.
    @State private var edition: Int
    @Environment(WatchModel.self) private var model
    @State private var isMoving = false
    @State private var isAtTop = true
    @State private var isThere = false

    init(list: Binding<NearbyList>, own: Binding<OwnList>, word: Binding<OwnWord?>, edition: Int) {
        (_list, _own, _word, inUse) = (list, own, word, edition)
        _edition = State(initialValue: edition)
    }

    /// Nil under another page.
    private var shown: WatchModel.Shown? {
        isThere ? .init(edition: list.isWaiting ? nil : inUse, own: word) : nil
    }

    private var moment: NearbyList.Moment { isMoving ? .moving : isAtTop ? .atTop : .furtherDown }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top < 60
            } action: {
                isAtTop = $1
            }
            .onChange(of: Version(edition: model.nearby.edition, place: model.nearby.place), initial: true) {
                let new = model.nearby
                if new.edition != edition, new.place != nil || !list.hikes.isEmpty {
                    edition = new.edition
                    list.renew(new.hikes, from: new.place, at: moment)
                } else if let place = new.place {
                    list.offer(new.hikes, from: place, at: moment)
                }
            }
            .onChange(of: model.own.word) { renewOwn() }
            .onChange(of: moment) {
                list.settle(at: moment)
                renewOwn()
            }
            .onChange(of: shown) { model.shows($1) }
            .onAppear {
                renewOwn()
                isThere = true
            }
            .onDisappear {
                isThere = false
                // It can be gone for good, and then nothing changes in it any more.
                model.shows(nil)
            }
    }

    /// They are on top, so everything else moves with them.
    private func renewOwn() {
        guard moment == .atTop || own == model.own.list else { return }
        (own, word) = (model.own.list, model.own.word)
    }
}

/// The name of a list, in it.
private struct Heading: View {
    let text: String
    var room: CGFloat?

    init(_ text: String, room: CGFloat? = nil) { (self.text, self.room) = (text, room) }

    var body: some View {
        NotCut(room: room ?? 0) {
            Text(text).font(.now).lineHeight(.tight).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
        }
        .listRowBackground(Color.clear)
    }
}

/// A heading in the first view, with so much room to the edge of the screen. That cuts neither the heading in two nor the row
/// under it: one of them begins below the edge.
private struct NotCut: Layout {
    let room: CGFloat
    /// Around the words, and how much of the next row makes it worth seeing.
    private static let (around, row) = (16.0, 70.0)

    /// How far down the words begin, and how high it all is.
    private func place(_ words: CGFloat) -> (top: CGFloat, height: CGFloat) {
        guard room > 0 else { return (0, words) }
        if words + Self.around > room { return (room, room + words) }
        return room < words + Self.around + Self.row ? ((room - words) / 2, room) : (0, words)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: words.width, height: place(words.height).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = ProposedViewSize(width: bounds.width, height: nil)
        let top = place(subviews[0].sizeThatFits(all).height).top
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + top), proposal: all)
    }
}

/// For all trails at once, so that the list needn't say it on every row.
private struct OldClosures: View {
    let read: Date
    /// There are newer ones, but they have stopped the app.
    let isStuck: Bool

    static var ground: some View { RoundedRectangle(cornerRadius: 14).fill(.careGround) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                MarkSign(mark: "!", color: .care)
                Text("Closures are old").font(.heading).lineHeight(.tight).foregroundStyle(.care)
            }
            Text(
                "Last read on \(Units.day(read)). Trails may have closed since. \(isStuck ? NoticeText.notOpened : NoticeText.getNew)"
            )
            .font(.words).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("old-closures")
    }
}

// MARK: All trails

/// A region or a place, and how many trails it has. Or another list.
private struct CountRow: View {
    let name: String
    let count: Int
    /// One of what is in it. Nil when the name says that.
    var of: String? = "trail"

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.heading).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(of.map { "\(count.formatted()) \($0)\(count == 1 ? "" : "s")" } ?? count.formatted())
                .font(.words).foregroundStyle(.soft)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct RegionRows: View {
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        ForEach(edition.regions.sorted { $0.name < $1.name }) { region in
            let places = model.places[region.id] ?? []
            // Isle Royale is one park, and needs no list for that.
            let step = places.count == 1 ? Step.place(region.id, places[0].id) : .region(region.id)
            NavigationLink(value: step) {
                CountRow(name: region.name, count: places.reduce(0) { $0 + $1.hikes.count })
            }
        }
    }
}

private struct RegionView: View {
    let region: Region.ID
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            Heading(edition.region(region)?.name ?? "")
            ForEach(model.places[region] ?? []) { place in
                NavigationLink(value: Step.place(region, place.id)) {
                    CountRow(name: place.name, count: place.hikes.count)
                }
            }
        }
    }
}

private struct PlaceView: View {
    let region: Region.ID
    let place: TrailPlace.ID
    @Environment(WatchModel.self) private var model

    var body: some View {
        let me = model.whereabouts.place
        List {
            Heading(place)
            ForEach(model.places[region]?.first { $0.id == place }?.hikes ?? []) { hike in
                NavigationLink(value: Step.hike(hike.id)) {
                    HikeRow(hike: hike, whereText: Nearby(hike: hike, away: me.map(hike.distance)).awayText)
                }
            }
        }
    }
}

private struct HikeRow: View {
    let hike: Hike
    /// Nil where nobody knows, and where the list says it already.
    let whereText: String?
    var isLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Never cut off: many names only differ at the end.
            Text(hike.name).font(isLarge ? .now : .heading).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            Text(hike.summary).foregroundStyle(.ink)
            if let whereText { Text(whereText).foregroundStyle(.soft) }
            NoticeFlag(notice: NoticeText(hike))
            if hike.mayBePrivate != nil { LandTitle(font: .words) }
        }
        .font(.words)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: The hiker's own

extension OwnList {
    /// As in Plan on the iPhone.
    fileprivate var otherRoutesName: String {
        otherRoutes.count == routes.count ? "Your routes" : "Your other routes"
    }

    /// The favorites that are there today: a trail can be gone from the newest data, and come back.
    fileprivate func shown(in edition: Edition) -> [Favorite] {
        favorites.filter { favorite in
            switch favorite {
            case .trail(let id): edition.outline(id) != nil
            case .route(let id): route(id) != nil
            }
        }
    }
}

private struct FavoriteRows: View {
    let favorites: [Favorite]
    let own: OwnList
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        ForEach(favorites, id: \.self) { favorite in
            switch favorite {
            case .trail(let id):
                if let hike = edition.outline(id) {
                    NavigationLink(value: Step.hike(id)) {
                        HikeRow(
                            hike: hike,
                            whereText: Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance)).whereText)
                    }
                }
            case .route(let id):
                if let route = own.route(id) {
                    NavigationLink(value: Step.route(id)) {
                        RouteRow(route: route, edition: edition, isAmongTrails: true)
                    }
                }
            }
        }
    }
}

/// Like the row of a trail. What is closed on it is only said once it was looked at.
private struct RouteRow: View {
    let route: Route
    let edition: Edition
    /// Then it says that it is a route.
    var isAmongTrails = false
    @Environment(WatchModel.self) private var model

    var body: some View {
        let glance = model.own.glance(at: route, in: edition)
        VStack(alignment: .leading, spacing: 2) {
            Text(route.name).font(.heading).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            Text(glance?.lengthLine(for: model.sender.pace) ?? Units.long(route.length)).foregroundStyle(.ink)
            if let glance { Text(glance.kindLine).foregroundStyle(.soft) }
            if let whereText = whereText(glance) { Text(whereText).foregroundStyle(.soft) }
            if let glance {
                NoticeFlag(notice: glance.notice)
                if glance.mayBePrivate { LandTitle(font: .words) }
            } else {
                Text("Checking closures").foregroundStyle(.soft)
            }
        }
        .font(.words)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: OwnTrails.Glance.Subject(route: route, edition: edition.number)) {
            await model.own.look(at: route, in: edition)
        }
    }

    private func whereText(_ glance: OwnTrails.Glance?) -> String? {
        let away = glance?.away(from: model.whereabouts.place).map(Hike.awayText)
        return isAmongTrails ? RouteView.whereText(away) : away
    }
}

/// The word and sign for a closure, as in a list.
struct NoticeFlag: View {
    let notice: NoticeText

    var body: some View {
        if let brief = notice.brief {
            HStack(spacing: 5) {
                NoticeSign(notice: notice)
                Text(brief).fontWeight(.bold).foregroundStyle(notice.color)
            }
        }
    }
}

/// For a trail on land that may be private, in a list and on its page.
struct LandTitle: View {
    var title = LandText.title
    let font: Font

    var body: some View {
        HStack(spacing: 5) {
            MarkSign(mark: "?", color: .care)
            Text(title).font(font).fontWeight(.bold).foregroundStyle(.care)
        }
    }
}

/// "!" or "?" on a colored circle.
struct MarkSign: View {
    let mark: String
    let color: Color
    @ScaledMetric private var size = 18

    var body: some View {
        Text(mark).font(.line).foregroundStyle(.careGround)
            .frame(width: size, height: size).background(color, in: .circle)
            .accessibilityHidden(true)
    }
}

private struct NoticeSign: View {
    let notice: NoticeText
    @ScaledMetric private var size = 18

    var body: some View {
        if let mark = notice.mark {
            MarkSign(mark: mark, color: notice.color)
        } else if notice.tone == .stop {
            Sign.closed.image.frame(width: size, height: size).foregroundStyle(notice.color)
        }
    }
}

extension NoticeText {
    /// Newer ones have stopped the app. Said wherever closures are spoken of, so that nobody takes those here for the newest.
    fileprivate static let notOpened = "Newer trails and closures from your iPhone couldn’t be opened."

    fileprivate var color: Color {
        switch tone {
        case .stop: .stop
        case .care: .care
        case .quiet: .ink
        }
    }

    fileprivate var ground: Color {
        switch tone {
        case .stop: .stopGround
        case .care: .careGround
        case .quiet: .mist
        }
    }
}

private struct StartButton: View {
    let hike: Hike
    var isMain = true
    @Environment(WatchModel.self) private var model

    var body: some View {
        let button = Button(model.starting == hike.startID ? "Finding you" : "Start hike") { model.start(hike) }
            .disabled(model.starting != nil)
        if isMain {
            // With a double tap it would start while what has to be read first is still above the edge or below it.
            button.buttonStyle(.main).handGestureShortcut(.primaryAction, isEnabled: !model.hasLeftNewerAside)
        } else {
            button.buttonStyle(.outline)
        }
    }
}

/// One hike before it starts, with the same rules as on the phone.
private struct HikeView: View {
    let id: Hike.ID
    let edition: Edition
    /// All of it, a moment after its outline is on screen. From which edition, as a newer one can have other closures.
    @State private var full: (hike: Hike, edition: Int)?
    /// As it was last, for when a newer edition no longer has it.
    @State private var last: Hike?

    var body: some View {
        let known = full.flatMap { $0.edition == edition.number ? $0.hike : nil }
        Group {
            if let hike = known ?? edition.outline(id) ?? last { HikePage(hike: hike) }
        }
        .task(id: edition.number) {
            last = edition.outline(id) ?? last
            if let hike = try? await edition.hike(id) { full = (hike, edition.number) }
        }
    }
}

/// One of the hiker's own routes, with the same rules as on the iPhone. Nothing about it can be changed here.
private struct RouteView: View {
    let id: Route.ID
    let edition: Edition
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var plan: (plan: RoutePlan, ground: MapGround, subject: OwnTrails.Glance.Subject)?
    /// As it was last, for when it was deleted on the iPhone meanwhile.
    @State private var last: Route?

    var body: some View {
        Group {
            if let route = model.own.list.route(id) ?? last {
                let subject = OwnTrails.Glance.Subject(route: route, edition: edition.number)
                page(route, plan.flatMap { $0.subject == subject ? ($0.plan, $0.ground) : nil })
                    .task(id: subject) {
                        last = route
                        let new = await model.own.plan(route, in: edition)
                        if !Task.isCancelled { plan = (new, MapGround(new), subject) }
                    }
            }
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { if model.session == nil, model.ask == nil { model.cancelStart() } }
    }

    /// "Your route, 3 mi away".
    static func whereText(_ away: String?) -> String {
        away.map { "Your route, \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? "Your route"
    }

    private func page(_ route: Route, _ shown: (plan: RoutePlan, ground: MapGround)?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let away = shown.flatMap { shown in
                    shown.plan.isReady ? model.whereabouts.place.map(shown.plan.hike.distance) : nil
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.name).font(.now).lineHeight(.tight).foregroundStyle(.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(Self.whereText(away.map(Hike.awayText))).foregroundStyle(.soft)
                }
                if let shown {
                    let plan = shown.plan
                    NoticeBlock(notice: NoticeText(plan))
                    if let own = OwnWayText(plan) {
                        UnsureBlock(title: OwnWayText.title, text: own.text).accessibilityIdentifier("own-way")
                    }
                    if let land = LandText(plan) {
                        UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land")
                    }
                    numbers(plan)
                    buttons(plan, isThere: away.map { $0 <= Hike.there } ?? false)
                    DrawnMap(ground: shown.ground)
                        .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                        .accessibilityElement()
                        .accessibilityLabel(
                            "\(plan.closed.isEmpty ? "" : "A part of it is closed. ")Map of \(route.name)")
                } else {
                    Text("Checking closures").font(.heading).foregroundStyle(.soft)
                    Text(Units.long(route.length)).foregroundStyle(.ink)
                }
            }
            .font(.words)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private func numbers(_ plan: RoutePlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plan.lengthLine(for: model.sender.pace)).foregroundStyle(.ink)
            Text(plan.kindLine).foregroundStyle(.soft)
            if let trails = plan.trailsLine { Text(trails).foregroundStyle(.soft) }
            if plan.isReady, plan.climb == nil, plan.time(for: model.sender.pace) != nil {
                Text("The time is for level ground.").foregroundStyle(.soft)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("numbers")
    }

    @ViewBuilder private func buttons(_ plan: RoutePlan, isThere: Bool) -> some View {
        if !plan.isReady {
            Button("Find another trail") { dismiss() }.buttonStyle(.main)
        } else if isThere {
            StartButton(hike: plan.hike)
        } else {
            if plan.hike.givesDirections {
                Button(plan.hike.toWhere) { plan.hike.drive(from: model.whereabouts.place) }.buttonStyle(.main)
            }
            StartButton(hike: plan.hike, isMain: !plan.hike.givesDirections)
        }
    }
}

private struct NoticeBlock: View {
    let notice: NoticeText
    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                NoticeSign(notice: notice)
                Text(notice.title).font(.heading).lineHeight(.tight).foregroundStyle(notice.color)
            }
            Text(model.hasLeftNewerAside ? "\(notice.text) \(NoticeText.notOpened)" : notice.text).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(notice.ground, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notice")
    }
}

/// That nobody knows whose land it is, or what is closed there.
private struct UnsureBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            LandTitle(title: title, font: .heading)
            Text(text).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.careGround, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct HikePage: View {
    /// In outline at first. Its closures are known, but not where it begins.
    let hike: Hike
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let near = Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance))
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hike.name).font(.now).lineHeight(.tight).foregroundStyle(.ink).accessibilityAddTraits(
                        .isHeader)
                    Text(near.awayText ?? hike.place).foregroundStyle(.soft)
                }
                NoticeBlock(notice: NoticeText(hike))
                if let land = LandText(hike) {
                    UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land")
                }
                Text(hike.summary).foregroundStyle(.ink)
                buttons(near)
                DrawnMap(ground: MapGround(hike))
                    .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                    .accessibilityElement().accessibilityLabel("Map of \(hike.name)")
            }
            .font(.words)
            .padding(.horizontal, 4)
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { if model.session == nil, model.ask == nil { model.cancelStart() } }
    }

    @ViewBuilder private func buttons(_ near: Nearby) -> some View {
        if hike.access.status == .closed {
            Button("Find another trail") { dismiss() }.buttonStyle(.main)
        } else if hike.isOutline {
            // For the moment until all of it is read. As many as after it, so that nothing jumps.
            Group {
                Button(near.isThere ? "Start hike" : hike.isShut ? "Find another trail" : "Directions") {}
                    .buttonStyle(.main)
                if !near.isThere { Button("Start hike") {}.buttonStyle(.outline) }
            }
            .disabled(true)
        } else if near.isThere {
            StartButton(hike: hike)
        } else {
            if hike.givesDirections {
                Button(hike.toWhere) { hike.drive(from: model.whereabouts.place) }.buttonStyle(.main)
            } else {
                Button("Find another trail") { dismiss() }.buttonStyle(.main)
            }
            StartButton(hike: hike, isMain: false)
        }
    }
}

/// What has to be asked before a hike starts.
struct AskView: View {
    let ask: WatchModel.Ask
    @Environment(WatchModel.self) private var model

    var body: some View {
        let hike = ask.hike
        switch ask {
        case .tooFar:
            QuestionView(question: .tooFar(model.whereabouts.place.map(hike.distance))) {
                if hike.givesDirections {
                    Button(hike.toWhere) {
                        model.ask = nil
                        hike.drive(from: model.whereabouts.place)
                    }
                    .buttonStyle(.main)
                    notNow
                } else {
                    Button("Not now") { model.ask = nil }.buttonStyle(.main)
                }
            }
        case .warned(_, let notice):
            QuestionView(question: .warned(notice)) {
                Button("Start hike") {
                    model.ask = nil
                    model.start(hike, isWarned: true)
                }
                .buttonStyle(.main)
                notNow
            }
        case .permission:
            QuestionView(
                question: StartQuestion(
                    title: hike.hasNoTrail
                        ? "TrailGood needs your location" : "We tap your wrist when you leave the trail",
                    texts: [
                        hike.hasNoTrail
                            ? "It saves where you walk, leads you back the way you came, and taps your wrist near the closed parts it knows of. To go on with the screen off it needs a workout in Apple Health. Notifications take over if that workout stops."
                            : "And when you come near a closed part. For that, TrailGood needs your location, and a workout in Apple Health to go on with the screen off. Notifications take over if that workout stops.",
                        "Your hike is saved on this watch and your iPhone, and in their backups. TrailGood never sends it anywhere else.",
                    ])
            ) {
                Button("Allow and start") {
                    model.ask = nil
                    model.allowAndStart(hike)
                }
                .buttonStyle(.main)
                notNow
            }
        case .permissionToFollow:
            QuestionView(
                question: StartQuestion(
                    title: "This hike is on your iPhone too",
                    texts: [
                        "To tap your wrist with the screen off this watch needs a workout in Apple Health, and to go on without your iPhone it needs your location."
                    ])
            ) {
                Button("Allow") {
                    model.ask = nil
                    Task { await model.allowToFollow() }
                }
                .buttonStyle(.main)
                notNow
            }
        }
    }

    private var notNow: some View { Button("Not now") { model.ask = nil }.buttonStyle(.outline) }
}

private struct AboutView: View {
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        let read = Units.day(edition.closuresRead)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("About the data").font(.now).accessibilityAddTraits(.isHeader)
                Text(
                    "\(edition.hikes.count.formatted()) trails in all of Michigan, put together on \(Units.day(edition.published))."
                )
                let isStuck = model.hasLeftNewerAside
                Text(
                    edition.closureAge(at: .now).isOld
                        ? "Closures are old, last read on \(read). \(isStuck ? NoticeText.notOpened : NoticeText.getNew)"
                        : "Closures read on \(read).\(isStuck ? " \(NoticeText.notOpened)" : "")"
                )
                Text(
                    "Newer trails and closures come from TrailGood on your iPhone, by themselves. So do your routes and favorites."
                )
                Text("Trails change and close. Posted signs and official notices come first.")
                Text(edition.attribution).font(.footnote)
            }
            .font(.words).foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }
}
