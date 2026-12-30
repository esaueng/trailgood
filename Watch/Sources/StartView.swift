import SwiftUI
import TrailKit

/// What can be opened from the list.
private enum Step: Hashable {
    case hike(Hike.ID), route(Route.ID), favorites, routes, regions, region(Region.ID), place(Region.ID, TrailPlace.ID),
        map, about, look
}

/// "Start a hike" and the map, and below them the favorites, the trails near the hiker, and the way to all others by region.
/// At a trailhead its trail is above all that, and one tap starts it.
struct StartView: View {
    /// What can be the first one.
    private enum Row { case trailhead, start }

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

    init(edition: Edition, nearby: WatchModel.Order, own: OwnList, word: OwnWord?) {
        self.edition = edition
        _list = State(initialValue: NearbyList(nearby.hikes, from: nearby.place, of: nearby.edition))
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
            ScrollViewReader { rows in
                List {
                    if let here { trailhead(here).id(Row.trailhead) }
                    // Without a trail the watch warns of closed parts too.
                    if model.hasLeftNewerAside, here == nil { notOpened }
                    StartTiles { path.append(.map) }.id(Row.start)
                    if !favorites.isEmpty {
                        Heading("Favorites")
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
                    Heading(near.isEmpty ? "Trails" : here == nil ? "Trails near you" : "Other trails")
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
                        NavigationLink(value: Step.hike(near.id)) {
                            HikeRow(hike: near.hike, whereText: near.awayText, edition: list.edition)
                        }
                    }
                    if near.isEmpty {
                        RegionRows(edition: edition)
                    } else {
                        NavigationLink(value: Step.regions) {
                            CountRow(name: "All of Michigan", count: edition.hikes.count)
                        }
                    }
                    NavigationLink(value: Step.about) { OneLine { Text("About the data") }.frame(minHeight: 44) }
                        .font(.words)
                    NavigationLink(value: Step.look) { ScreenRow() }
                }
                // The headings are as high as their words.
                .environment(\.defaultMinListRowHeight, 20)
                .modifier(KeepsStill(list: $list, own: $own, word: $word, edition: edition.number))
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
                    case .look: ScreenSetting()
                    }
                }
                .onChange(of: model.listCalls) {
                    rows.scrollTo(here == nil ? Row.start : .trailhead, anchor: .top)
                }
            }
        }
        // Not in the list: under another page that hears of nothing.
        .onChange(of: model.listCalls) { path = [] }
        .task(id: phase) { if phase == .active { await whereabouts.keepLooking() } }
        .task(id: whereabouts.place) { await model.sortTrails() }
    }

    private func trailhead(_ near: Nearby) -> some View {
        TrailheadCard(near: near, edition: edition) {
            NavigationLink(value: Step.hike(near.id)) { TrailheadMap(near: near, from: list.edition, edition: edition) }
                .buttonStyle(.plain)
        } first: {
            // Whoever starts right here has to have seen it.
            if model.hasLeftNewerAside { notOpened }
        }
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

    @ViewBuilder private func locationRow(_ whereabouts: Whereabouts) -> some View {
        if let issue = whereabouts.issue {
            Text(issue.text).font(.words).foregroundStyle(.care).listRowBackground(Color.clear)
        } else {
            Button {
                Task { await whereabouts.look(asking: true) }
            } label: {
                OneLine { Text(whereabouts.isLooking ? "Finding you" : "Show the nearest first") }.frame(minHeight: 44)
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
                    list.renew(new.hikes, from: new.place, of: new.edition, at: moment)
                } else if let place = new.place {
                    list.offer(new.hikes, from: place, of: new.edition, at: moment)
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

    init(_ text: String) { self.text = text }

    var body: some View {
        Name(text).font(.own(.heavy, 20, like: .title3)).tightLines().foregroundStyle(.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 5)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 2, trailing: 4))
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
            OneLine(least: .xSmall) {
                HStack(spacing: 5) {
                    MarkSign(mark: "!", color: .care)
                    Text("Closures are old").font(.heading).tightLines().foregroundStyle(.care)
                }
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
            Name(name).font(.heading).tightLines().foregroundStyle(.ink)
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
                    HikeRow(
                        hike: hike, whereText: Nearby(hike: hike, away: me.map(hike.distance)).awayText,
                        edition: model.placesEdition)
                }
            }
        }
    }
}

private struct HikeRow: View {
    let hike: Hike
    /// Nil where nobody knows, and where the list says it already.
    let whereText: String?
    /// The one that `hike` is from, as its closures are on the small map. That is not always the one in use.
    let edition: Int
    @Environment(WatchModel.self) private var model

    var body: some View {
        MapRow(subject: .init(hike, in: edition)) {
            // Never cut off: many names only differ at the end.
            Name(hike.name).font(.heading).tightLines().foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            RowLength(text: hike.lengthLine(for: model.sender.pace))
            if let whereText { Text(whereText).foregroundStyle(.soft) }
        } flags: {
            NoticeFlag(notice: NoticeText(hike))
            if hike.mayBePrivate != nil { LandTitle(font: .words) }
        }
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
                            whereText: Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance)).awayText
                                ?? hike.place,
                            edition: edition.number)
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
        MapRow(subject: .init(route, isReady: glance?.starts.isEmpty == false, in: edition.number)) {
            Name(route.name).font(.heading).tightLines().foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            RowLength(text: glance?.lengthLine(for: model.sender.pace) ?? Units.long(route.length))
            if let whereText = whereText(glance) { Text(whereText).foregroundStyle(.soft) }
        } flags: {
            if let glance {
                NoticeFlag(notice: glance.notice)
                if glance.mayBePrivate { LandTitle(font: .words) }
            } else {
                Text("Checking closures").foregroundStyle(.soft)
            }
        }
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
    /// Also when nothing is listed. A list doesn't say that on every row.
    var isAlways = false

    var body: some View {
        if let brief = notice.brief ?? (isAlways ? notice.title : nil) {
            OneLine(least: .xSmall) {
                HStack(spacing: 5) {
                    NoticeSign(notice: notice)
                    Text(brief).fontWeight(notice.brief == nil ? nil : .bold).foregroundStyle(notice.color)
                }
            }
        }
    }
}

/// For a trail on land that may be private, in a list and on its page.
struct LandTitle: View {
    var title = LandText.title
    let font: Font

    var body: some View {
        OneLine(least: .xSmall) {
            HStack(spacing: 5) {
                MarkSign(mark: "?", color: .care)
                Text(title).font(font).fontWeight(.bold).foregroundStyle(.care)
            }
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
    /// The same in a few words.
    fileprivate static let notNewest = "Not the newest closures"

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

struct StartButton: View {
    let hike: Hike
    var isMain = true
    var height: Double?
    @Environment(WatchModel.self) private var model

    var body: some View {
        let button = Button(model.starting == hike.startID ? "Finding you" : "Start hike") { model.start(hike) }
            .disabled(model.starting != nil)
        if isMain {
            // With a double tap it would start while what has to be read first can still be above the edge.
            button.buttonStyle(MainButton(height: height)).handGestureShortcut(
                .primaryAction, isEnabled: !model.hasLeftNewerAside)
        } else {
            button.buttonStyle(.outline)
        }
    }
}

/// What the first screen of a trail or a route says before it starts: its name, how far away and how long it is, what is closed
/// in a few words, and "Start hike". All that explains it is right below.
private struct StartPage<Main: View, Rest: View>: View {
    let name: String
    let whereText: String
    let length: String
    /// Nil until it is known.
    let notice: NoticeText?
    /// What nobody knows of it, in as few words.
    var doubts: [String] = []
    @ViewBuilder var button: Main
    @ViewBuilder var rest: Rest
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen

    var body: some View {
        FirstView(below: screen.isSmall ? .words : .moreWords, scrolls: true) {
            Name(name).font(.own(.heavy, screen.between(17, 22), like: .title3)).tightLines()
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 1) {
                Whereabout(text: whereText, isBelow: false)
                OneLine(least: .xSmall) { Text(length) }
                // Of the same size.
                OneLine(least: .xSmall) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let notice { NoticeFlag(notice: notice, isAlways: true) }
                        ForEach(doubts, id: \.self) { LandTitle(title: $0, font: .words) }
                        if model.hasLeftNewerAside { LandTitle(title: NoticeText.notNewest, font: .words) }
                    }
                }
            }
            .font(.words)
        } button: {
            button
        } rest: {
            VStack(alignment: .leading, spacing: 10) {
                Whereabout(text: whereText, isBelow: true)
                rest
            }
            .font(.words)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
        .environment(\.buttonHeight, screen.startHeight)
        // Nothing starts once the hiker has gone back.
        .onDisappear { model.hasLeftPage() }
    }

    /// How far away it is. With a long name that comes below the button.
    private struct Whereabout: View {
        let text: String
        let isBelow: Bool
        @Environment(\.isBrief) private var isBrief

        var body: some View {
            if isBrief == isBelow { OneLine(least: .xSmall) { Text(text) }.foregroundStyle(.soft) }
        }
    }
}

/// The way there in Apple Maps.
private struct DirectionsButton: View {
    let hike: Hike
    @Environment(WatchModel.self) private var model

    var body: some View {
        Button("Directions") { hike.drive(from: model.whereabouts.place) }.buttonStyle(.outline)
            .accessibilityLabel(hike.toWhere)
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
    }

    /// "Your route, 3 mi away".
    static func whereText(_ away: String?) -> String {
        away.map { "Your route, \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? "Your route"
    }

    private func page(_ route: Route, _ shown: (plan: RoutePlan, ground: MapGround)?) -> some View {
        let plan = shown?.plan
        let away = plan.flatMap { plan in
            plan.isReady ? model.whereabouts.place.map(plan.hike.distance) : nil
        }
        let isThere = away.map { $0 <= Hike.there } ?? false
        return StartPage(
            name: route.name, whereText: Self.whereText(away.map(Hike.awayText)),
            length: plan?.lengthLine(for: model.sender.pace) ?? Units.long(route.length),
            notice: plan.map { NoticeText($0) }, doubts: plan.map { Doubt.all($0).map(\.title) } ?? []
        ) {
            if let plan {
                if plan.isReady {
                    StartButton(hike: plan.hike)
                } else {
                    Button("Find another trail") { dismiss() }.buttonStyle(.main)
                }
            } else {
                // The button comes in its place, so nothing moves under the finger.
                Button("Checking closures") {}.buttonStyle(.main).disabled(true)
            }
        } rest: {
            if let shown {
                let plan = shown.plan
                if plan.isReady, !isThere, plan.hike.givesDirections {
                    DirectionsButton(hike: plan.hike)
                }
                NoticeBlock(notice: NoticeText(plan))
                if let own = OwnWayText(plan) {
                    UnsureBlock(title: OwnWayText.title, text: own.text).accessibilityIdentifier("own-way")
                }
                if let land = LandText(plan) {
                    UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land")
                }
                numbers(plan)
                DrawnMap(ground: shown.ground)
                    .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                    .accessibilityElement()
                    .accessibilityLabel(
                        "\(plan.closed.isEmpty ? "" : "A part of it is closed. ")Map of \(route.name)")
            }
        }
    }

    private func numbers(_ plan: RoutePlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plan.kindLine).foregroundStyle(.ink)
            if let trails = plan.trailsLine { Text(trails).foregroundStyle(.soft) }
            if plan.isReady, plan.climb == nil, plan.time(for: model.sender.pace) != nil {
                Text("The time is for level ground.").foregroundStyle(.soft)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("numbers")
    }

}

private struct NoticeBlock: View {
    let notice: NoticeText
    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                NoticeSign(notice: notice)
                Text(notice.title).font(.heading).tightLines().foregroundStyle(notice.color)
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

    /// Nobody can say that a walk avoids what is closed, and the hiker isn't there yet. Then starting isn't what comes first.
    private func isBetterLeft(_ near: Nearby) -> Bool { hike.isShut && !near.isThere }

    var body: some View {
        let near = Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance))
        let isClosed = hike.access.status == .closed
        StartPage(
            name: hike.name, whereText: near.awayText ?? hike.place, length: hike.lengthLine(for: model.sender.pace),
            notice: NoticeText(hike), doubts: Doubt.all(hike).map(\.title)
        ) {
            if isClosed || isBetterLeft(near) {
                Button("Find another trail") { dismiss() }.buttonStyle(.main)
            } else {
                // For the moment until all of it is read there is nothing to start.
                StartButton(hike: hike).disabled(hike.isOutline)
            }
        } rest: {
            if !isClosed, !near.isThere {
                if isBetterLeft(near) {
                    StartButton(hike: hike, isMain: false).disabled(hike.isOutline)
                } else {
                    DirectionsButton(hike: hike).disabled(hike.isOutline)
                }
            }
            NoticeBlock(notice: NoticeText(hike))
            if let land = LandText(hike) {
                UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land")
            }
            if let kind = hike.kindLine { Text(kind).foregroundStyle(.ink) }
            DrawnMap(ground: MapGround(hike))
                .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                .accessibilityElement().accessibilityLabel("Map of \(hike.name)")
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
        case .warned(_, let notice): startOrNot(.warned(notice))
        case .unseen(_, let notice, let doubts): startOrNot(.unseen(hike, notice, doubts))
        case .permission:
            PermissionQuestion(hike: hike) {
                model.ask = nil
                model.allowAndStart(hike)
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

    private func startOrNot(_ question: StartQuestion) -> some View {
        QuestionView(question: question) {
            Button("Start hike") { model.startAsAsked(ask) }.buttonStyle(.main)
            notNow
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
