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
    #if DEBUG
        @Environment(\.tally) private var tally
    #endif

    init(edition: Edition, nearby: WatchModel.Order, own: OwnList, word: OwnWord?) {
        self.edition = edition
        _list = State(initialValue: NearbyList(nearby.hikes, from: nearby.place, of: nearby.edition))
        _own = State(initialValue: own)
        _word = State(initialValue: word)
    }

    var body: some View {
        #if DEBUG
            let _ = tally?.count(.list)
        #endif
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
                    StartTiles(isUnderATrail: here != nil) { path.append(.map) }.id(Row.start)
                    if !favorites.isEmpty {
                        Heading("Favorites", sign: "star.fill")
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
                    // Nothing to tell apart when they are all there is. Without a location the button for it is the first of them.
                    if !near.isEmpty, !favorites.isEmpty || !own.otherRoutes.isEmpty {
                        Heading("Trails near you", sign: "location.fill")
                    }
                    if !model.hasLeftNewerAside, edition.closureAge(at: .now).isOld {
                        OldClosures(read: edition.closuresRead, isStuck: false).listRowBackground(OldClosures.ground)
                    }
                    if near.isEmpty { locationRow(whereabouts) }
                    if model.sender.waiting > 0 {
                        let count = model.sender.waiting
                        OneLine(least: .xSmall) {
                            Label("\(count) hike\(count == 1 ? " waits" : "s wait")", systemImage: "iphone")
                        }
                        .font(.words).foregroundStyle(.soft).listRowBackground(Color.clear)
                        .accessibilityElement()
                        .accessibilityLabel(
                            count == 1
                                ? "1 finished hike goes to your iPhone once that is near."
                                : "\(count) finished hikes go to your iPhone once that is near."
                        )
                        .accessibilityAddTraits(.isStaticText)
                    }
                    ForEach(near.dropFirst(here == nil ? 0 : 1)) { near in
                        NavigationLink(value: Step.hike(near.id)) {
                            HikeRow(hike: near.hike, away: near.away, edition: list.edition)
                        }
                    }
                    if near.isEmpty {
                        RegionRows(edition: edition)
                    } else {
                        NavigationLink(value: Step.regions) {
                            CountRow(name: "All of Michigan", count: edition.hikes.count)
                        }
                    }
                    let look = HikeScreen.choice.value.screen.name
                    NavigationLink(value: Step.look) {
                        SignRow(symbol: "applewatch", name: look, spoken: "Hike screen, \(look)")
                    }
                    .accessibilityIdentifier("hike-screen")
                    NavigationLink(value: Step.about) {
                        SignRow(symbol: "info.circle", name: "About", spoken: "About the data")
                    }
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
        .modifier(SortsTrails())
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
            Text("\(NoticeText.notOpened) These are from \(Units.day(edition.closuresRead)).")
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
                HStack(spacing: 8) {
                    if whereabouts.isLooking {
                        ProgressView().frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "location.fill").frame(minWidth: 22)
                    }
                    OneLine(least: .xSmall) { Text("Near you") }
                }
                .frame(minHeight: 44)
            }
            .font(.heading).foregroundStyle(.lake)
            .accessibilityLabel(whereabouts.isLooking ? "Finding you" : "Show the nearest first")
            .disabled(whereabouts.isLooking)
        }
    }
}

/// From where the hiker is now. It alone hears of every new place: the list only has to be made again once the trails are sorted.
private struct SortsTrails: ViewModifier {
    @Environment(WatchModel.self) private var model

    func body(content: Content) -> some View {
        content.task(id: model.whereabouts.place) { await model.sortTrails() }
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

/// The name of a list, in it. Where a sign says the same it is enough.
private struct Heading: View {
    let text: String
    let sign: String?

    init(_ text: String, sign: String? = nil) { (self.text, self.sign) = (text, sign) }

    var body: some View {
        Group {
            if let sign {
                Image(systemName: sign).font(.system(.footnote, weight: .heavy)).foregroundStyle(.lake)
                    .accessibilityLabel(text)
            } else {
                Name(text).font(.own(.heavy, 20, like: .title3)).tightLines().foregroundStyle(.ink)
            }
        }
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
            Text("From \(Units.day(read)). \(isStuck ? NoticeText.notOpened : "Open TrailGood on your iPhone.")")
                .font(.words).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel(
            "Closures are old. From \(Units.day(read)). \(isStuck ? NoticeText.notOpened : NoticeText.getNew)"
        )
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("old-closures")
    }
}

// MARK: All trails

/// A region or a place, and how many trails it has. Or another list.
struct CountRow: View {
    let name: String
    let count: Int
    /// One of what is in it, for VoiceOver. Nil when the name says that.
    var of: String? = "trail"
    @Environment(\.screen) private var screen
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.legibilityWeight) private var legibility

    /// The number is never smaller than it is set, and the name has the rest.
    private var room: Double {
        let number = WordWidth(font: .words.monospacedDigit(), legibility: legibility)
        return RowRoom.ofTheApp.inside(screen) - 6 - number.of(count.formatted(), at: min(textSize, .accessibility1))
    }

    var body: some View {
        HStack(spacing: 6) {
            Name(name).font(.heading).tightLines().foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.room, room)
            Text(count.formatted()).font(.words).monospacedDigit().foregroundStyle(.soft).fixedSize()
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .asRow(on: screen)
        .frame(minHeight: 36).padding(.vertical, 4)
        .accessibilityElement()
        .accessibilityLabel(
            "\(name), \(count.formatted())\(of.map { " \($0)\(count == 1 ? "" : "s")" } ?? "")")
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
                    HikeRow(hike: hike, away: me.map(hike.distance), edition: model.placesEdition)
                }
            }
        }
    }
}

struct HikeRow: View {
    let hike: Hike
    /// m. Nil where nobody knows.
    let away: Double?
    /// Said instead of that.
    var place: String?
    /// The one that `hike` is from, as its closures are on the small map. That is not always the one in use.
    let edition: Int
    @Environment(WatchModel.self) private var model

    var body: some View {
        let notice = NoticeText(hike)
        MapRow(subject: .init(hike, in: edition)) {
            // Never cut off: many names only differ at the end.
            Name(hike.name).font(.heading).tightLines().foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            RowLength(text: hike.lengthLine(for: model.sender.pace))
            RowPlace(
                away: away, place: place,
                doubts: [notice.doubt, hike.mayBePrivate.map { _ in LandText.title }].compactMap(\.self))
        } flags: {
            if notice.doubt == nil { NoticeFlag(notice: notice) }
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
                            hike: hike, away: model.whereabouts.place.map(hike.distance), place: hike.place,
                            edition: edition.number)
                    }
                }
            case .route(let id):
                if let route = own.route(id) {
                    NavigationLink(value: Step.route(id)) { RouteRow(route: route, edition: edition) }
                }
            }
        }
    }
}

/// Like the row of a trail. What is closed on it is only said once it was looked at.
private struct RouteRow: View {
    let route: Route
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        let glance = model.own.glance(at: route, in: edition)
        MapRow(subject: .init(route, isReady: glance?.starts.isEmpty == false, in: edition.number)) {
            Name(route.name).font(.heading).tightLines().foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            RowLength(text: glance?.lengthLine(for: model.sender.pace) ?? Units.long(route.length))
            if let glance {
                RowPlace(
                    away: glance.away(from: model.whereabouts.place),
                    doubts: [glance.notice.doubt, glance.mayBePrivate ? LandText.title : nil].compactMap(\.self))
            } else {
                // So that nobody takes it for a route without anything closed.
                Image(systemName: "ellipsis").foregroundStyle(.soft).accessibilityLabel("Checking closures")
            }
        } flags: {
            if let glance, glance.notice.doubt == nil { NoticeFlag(notice: glance.notice) }
        }
        .task(id: OwnTrails.Glance.Subject(route: route, edition: edition.number)) {
            await model.own.look(at: route, in: edition)
        }
    }
}

/// The word and sign for a closure. Nothing when none is listed: that is no news, and the page says it in full further down.
struct NoticeFlag: View {
    let notice: NoticeText
    @Environment(\.font) private var font
    @Environment(\.room) private var room
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.legibilityWeight) private var legibility

    var body: some View {
        if let brief = notice.brief {
            if let room, let font {
                let size = WordWidth(font: font.weight(.bold), legibility: legibility).first(
                    of: textSize.different(OneLine<Text>.sizes), where: [brief], fit: room
                ) { WordWidth.scaled(NoticeSign.side, at: $0) + 5 }
                flag(brief).lineLimit(size == nil ? nil : 1).dynamicTypeSize(...(size ?? textSize))
            } else {
                OneLine(least: .xSmall) { flag(brief) }
            }
        }
    }

    private func flag(_ brief: String) -> some View {
        HStack(spacing: 5) {
            NoticeSign(notice: notice)
            Text(brief).fontWeight(.bold).foregroundStyle(notice.color)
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
    static let side = 18.0
    @ScaledMetric private var size = Self.side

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

    /// What nobody knows, where a list only has a "?". Nil for what is known to be closed.
    fileprivate var doubt: String? { mark == "?" ? brief : nil }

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
        let isLooking = model.starting == hike.startID
        let button = Button {
            model.start(hike)
        } label: {
            if isLooking { Waiting(words: "Finding you") } else { Text("Start") }
        }
        .accessibilityLabel(isLooking ? "Finding you" : "Start hike")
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

/// What the first screen of a trail or a route says before it starts: its name, how long it is and how far away, what is closed
/// in a few words, and the button to start. All that explains it is right below.
private struct StartPage<Main: View, Rest: View>: View {
    let name: String
    /// m
    var away: Double?
    /// Said instead of that.
    var place: String?
    let length: String
    /// The way there in Apple Maps, next to the button. Nil when there is none to show.
    var drive: Hike?
    /// Nil until it is known.
    let notice: NoticeText?
    /// What nobody knows of it, in as few words.
    var doubts: [String] = []
    /// Comes first below the button, so that no words are cut by the edge of the screen. Nil until it is known.
    var map: PageMap?
    @ViewBuilder var button: Main
    @ViewBuilder var rest: Rest
    @Environment(WatchModel.self) private var model
    @Environment(\.screen) private var screen

    var body: some View {
        FirstView(below: screen.isSmall ? .words : .moreWords, scrolls: true) {
            Title(name: name)
            VStack(alignment: .leading, spacing: 2) {
                OneLine(least: .xSmall) { Text(length.inShort) }.accessibilityElement().accessibilityLabel(length)
                    .accessibilityAddTraits(.isStaticText)
                Whereabout(away: away, place: place, isBelow: false)
                // Of the same size.
                OneLine(least: .xSmall) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let notice { NoticeFlag(notice: notice) }
                        ForEach(doubts, id: \.self) { LandTitle(title: $0, font: .words) }
                        if model.hasLeftNewerAside { LandTitle(title: NoticeText.notNewest, font: .words) }
                    }
                }
            }
            .font(.words)
        } button: {
            HStack(spacing: 5) {
                button
                if let drive {
                    SignButton(
                        symbol: "arrow.triangle.turn.up.right.diamond.fill", name: drive.toWhere,
                        width: screen.between(46, 56), height: screen.startHeight
                    ) { drive.drive(from: model.whereabouts.place) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } rest: {
            VStack(alignment: .leading, spacing: 10) {
                map
                WholeName(name: name)
                Whereabout(away: away, place: place, isBelow: true)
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

    /// The longest names are smaller, so that the button stays in sight.
    private struct Title: View {
        let name: String
        @Environment(\.isBrief) private var isBrief
        @Environment(\.nameLines) private var lines
        @Environment(\.screen) private var screen

        var body: some View {
            Name(name).lineLimit(lines)
                .font(
                    .own(.heavy, isBrief ? screen.between(14, 17) : screen.between(17, 22), like: .title3)
                )
                .tightLines().accessibilityAddTraits(.isHeader)
        }
    }

    /// Of a name that is cut above the button. VoiceOver has read all of it there.
    private struct WholeName: View {
        let name: String
        @Environment(\.nameLines) private var lines

        var body: some View {
            if lines != nil { Text(name).font(.heading).tightLines().accessibilityHidden(true) }
        }
    }

    /// How far away it is. With a long name that comes below the button.
    private struct Whereabout: View {
        let away: Double?
        let place: String?
        let isBelow: Bool
        @Environment(\.isBrief) private var isBrief

        var body: some View {
            if isBrief == isBelow {
                if let away {
                    OneLine(least: .xSmall) { AwayLine(away) }
                } else if let place {
                    OneLine(least: .xSmall) { Text(place) }.foregroundStyle(.soft)
                }
            }
        }
    }
}

/// Where starting isn't what comes first.
private struct OtherTrails: View {
    let action: () -> Void

    var body: some View {
        Button("Other trails", action: action).buttonStyle(MainButton(least: .xSmall))
            .accessibilityLabel("Find another trail")
    }
}

/// The small map of a page, right under its button.
private struct PageMap: View {
    let ground: MapGround
    let spoken: String

    var body: some View {
        DrawnMap(ground: ground).frame(height: 130).clipShape(.rect(cornerRadius: 22))
            .accessibilityElement().accessibilityLabel(spoken)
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

    private func page(_ route: Route, _ shown: (plan: RoutePlan, ground: MapGround)?) -> some View {
        let plan = shown?.plan
        let away = plan.flatMap { plan in
            plan.isReady ? model.whereabouts.place.map(plan.hike.distance) : nil
        }
        let isThere = away.map { $0 <= Hike.there } ?? false
        return StartPage(
            name: route.name, away: away, length: plan?.lengthLine(for: model.sender.pace) ?? Units.long(route.length),
            drive: plan.flatMap { $0.isReady && !isThere && $0.hike.givesDirections ? $0.hike : nil },
            notice: plan.map { NoticeText($0) }, doubts: plan.map { Doubt.all($0).map(\.title) } ?? [],
            map: shown.map {
                PageMap(
                    ground: $0.ground,
                    spoken: "\($0.plan.closed.isEmpty ? "" : "A part of it is closed. ")Map of \(route.name)")
            }
        ) {
            if let plan {
                if plan.isReady {
                    StartButton(hike: plan.hike)
                } else {
                    OtherTrails { dismiss() }
                }
            } else {
                // The button comes in its place, so nothing moves under the finger.
                Button {
                } label: {
                    Waiting(words: "Checking closures")
                }
                .buttonStyle(.main).disabled(true)
            }
        } rest: {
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
            name: hike.name, away: near.away, place: hike.place, length: hike.lengthLine(for: model.sender.pace),
            drive: isClosed || near.isThere || isBetterLeft(near) || hike.isOutline ? nil : hike,
            notice: NoticeText(hike), doubts: Doubt.all(hike).map(\.title),
            map: PageMap(ground: MapGround(hike), spoken: "Map of \(hike.name)")
        ) {
            if isClosed || isBetterLeft(near) {
                OtherTrails { dismiss() }
            } else {
                // For the moment until all of it is read there is nothing to start.
                StartButton(hike: hike).disabled(hike.isOutline)
            }
        } rest: {
            if !isClosed, isBetterLeft(near) {
                StartButton(hike: hike, isMain: false).disabled(hike.isOutline)
            }
            NoticeBlock(notice: NoticeText(hike))
            if let land = LandText(hike) {
                UnsureBlock(title: LandText.title, text: land.text).accessibilityIdentifier("land")
            }
            if let kind = hike.kindLine { Text(kind).foregroundStyle(.ink) }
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
                    Button("Directions") {
                        model.ask = nil
                        hike.drive(from: model.whereabouts.place)
                    }
                    .buttonStyle(.main).accessibilityLabel(hike.toWhere)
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
