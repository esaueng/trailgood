import SwiftUI
import TrailKit

/// The hikes of the pack on a map and in a list, the nearest first once the app knows where the hiker is.
struct FindView: View {
    enum Filter: String, CaseIterable {
        case hour = "Under 1 hour"
        case two = "Under 2 hours"
        case loops = "Loops"

        func shows(_ hike: Hike) -> Bool {
            guard let walk = hike.walk else { return false }
            return switch self {
            case .hour: walk.hours < 1
            case .two: walk.hours < 2
            case .loops: walk.isLoop
            }
        }
    }

    /// How much of the screen the tabs take, with what is below them.
    private static let tabs = 83.0

    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var filter: Filter?
    @State private var path: [Hike.ID] = []
    @State private var draft: RouteDraft?
    @State private var list: NearbyList

    init(pack: OfflinePack, nearby: NearbyList) {
        self.pack = pack
        _list = State(initialValue: nearby)
    }

    var body: some View {
        let hikes = list.hikes.filter { filter?.shows($0.hike) ?? true }
        NavigationStack(path: $path) {
            GeometryReader { space in
                // Of the whole screen: without the tabs, as while a hike is open, there is more room for the page. If that
                // changed it, the map and the list would jump on the way back.
                let screen = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
                // Large words need the room more than the map.
                let high = screen * (textSize.isAccessibilitySize ? 0.185 : 0.342)
                VStack(spacing: -26) {
                    AreaMapView(
                        hikes: hikes.map(\.hike), pack: pack, place: model.whereabouts.place,
                        insets: UIEdgeInsets(top: space.safeAreaInsets.top + 20, left: 34, bottom: 52, right: 34)
                    ) { path = [$0.id] }
                    .overlay(alignment: .bottomTrailing) { MapCredit().padding(.bottom, 26) }
                    .overlay(alignment: .top) { UnderClock(height: space.safeAreaInsets.top) }
                    .frame(height: high + 26 + space.safeAreaInsets.top)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Map of the trails. They are all in the list below.")
                    .overlay(alignment: .topTrailing) {
                        Button("Build a route") { draft = RouteDraft() }.buttonStyle(OnMapButton())
                            .padding(.trailing, 12).padding(.top, space.safeAreaInsets.top + 4)
                    }
                    rows(hikes)
                        .contentMargins(
                            .bottom, max(space.safeAreaInsets.bottom, Self.tabs), for: .scrollContent
                        )
                        .background(.paper, in: .rect(topLeadingRadius: 26, topTrailingRadius: 26))
                        .clipShape(.rect(topLeadingRadius: 26, topTrailingRadius: 26))
                }
                // The list goes on under the tabs.
                .ignoresSafeArea()
            }
            .background(.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Find")
            .navigationDestination(for: Hike.ID.self) { id in
                if let hike = pack.hike(id) { HikeView(hike: hike, pack: pack) { path = [] } }
            }
        }
        .buildsRoute($draft)
    }

    private func rows(_ hikes: [Nearby]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                FindHeading(pack: pack, isNearestFirst: list.place != nil).padding(.top, 20)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips }
                    VStack(alignment: .leading, spacing: 8) { chips }
                }
                .padding(.top, 12).padding(.bottom, 4)
                if hikes.isEmpty {
                    Text("None of the trails here fit that.").foregroundStyle(.ink).padding(.vertical, 20)
                }
                HikeRows(hikes: hikes, pack: pack)
            }
            .padding(.horizontal, 18)
        }
        // The heading and the filters are above the first one.
        .keepsStill($list, top: 120)
    }

    private var chips: some View {
        ForEach(Filter.allCases, id: \.self) { chip in
            let isOn = filter == chip
            Button {
                filter = isOn ? nil : chip
            } label: {
                Text(chip.rawValue)
                    .font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout)).lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .foregroundStyle(isOn ? Color.paper : .ink)
                    .background(isOn ? Color.ink : .clear, in: .capsule)
                    .overlay { Capsule().strokeBorder(isOn ? Color.ink : .soft, lineWidth: 1.5) }
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

/// What the list of Find shows, and how to have the nearest first. A view of its own, so that looking for the hiker
/// changes nothing else.
private struct FindHeading: View {
    let pack: OfflinePack
    /// As the hikes below it stand now, which can be a moment after the hiker was found.
    let isNearestFirst: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let whereabouts = model.whereabouts
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Text(isNearestFirst ? "Trails near you" : "Trails")
                    .font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                NavigationLink {
                    SettingsView(pack: pack)
                } label: {
                    Image(systemName: "gearshape").font(.title2).foregroundStyle(.lake)
                        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Settings")
            }
            if isNearestFirst {
                Text("Nearest first").foregroundStyle(.soft)
            } else {
                Text("Northeast Michigan, from A to Z").foregroundStyle(.soft)
                if let issue = whereabouts.issue {
                    IssueText(issue: issue).padding(.top, 10)
                } else {
                    Button {
                        Task { await whereabouts.look(asking: true) }
                    } label: {
                        Label(whereabouts.isLooking ? "Finding you" : "Show the nearest first", systemImage: "location")
                            .font(.heading).foregroundStyle(.lake).frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(whereabouts.isLooking)
                }
            }
        }
    }
}

/// Shows a new order of the hikes only when it moves nothing under the finger (`NearbyList`).
private struct KeepsStill: ViewModifier {
    @Binding var list: NearbyList
    /// How far the list can be scrolled with its first hike still in sight, points.
    let top: Double
    @Environment(AppModel.self) private var model
    @State private var isMoving = false
    @State private var isAtTop = true

    private var moment: NearbyList.Moment { isMoving ? .moving : isAtTop ? .atTop : .furtherDown }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top < top
            } action: {
                isAtTop = $1
            }
            .onChange(of: model.nearby.place, initial: true) {
                if let place = model.nearby.place { list.offer(model.nearby.hikes, from: place, at: moment) }
            }
            .onChange(of: moment) { list.settle(at: moment) }
    }
}

extension View {
    fileprivate func keepsStill(_ list: Binding<NearbyList>, top: Double) -> some View {
        modifier(KeepsStill(list: list, top: top))
    }
}

/// All hikes by name or park, and the hiker's own routes.
struct SearchView: View {
    let pack: OfflinePack
    let findAnother: () -> Void
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var path: [Hike.ID] = []
    @State private var list: NearbyList

    init(pack: OfflinePack, nearby: NearbyList, findAnother: @escaping () -> Void) {
        (self.pack, self.findAnother) = (pack, findAnother)
        _list = State(initialValue: nearby)
    }

    var body: some View {
        let hikes = list.hikes.filter {
            search.isEmpty || $0.hike.name.localizedStandardContains(search)
                || $0.hike.place.localizedStandardContains(search)
        }
        let routes = model.routes.filter { search.isEmpty || $0.route.name.localizedStandardContains(search) }
        let isEmpty = hikes.isEmpty && routes.isEmpty
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Only what was searched for goes before the hikes.
                    if !search.isEmpty {
                        ForEach(routes) { plan in
                            Button {
                                model.show(.route(plan.id))
                            } label: {
                                RouteRow(plan: plan, pack: pack)
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(.rule).frame(height: 1)
                        }
                    }
                    HikeRows(hikes: hikes, pack: pack)
                    if !isEmpty { SmallMapsCredit() }
                }
                .padding(.horizontal, 18)
            }
            // The first one begins at the top, with this much space above its words.
            .keepsStill($list, top: 13)
            .background(.paper)
            .overlay {
                if isEmpty {
                    if model.hasReadRoutes { ContentUnavailableView.search(text: search) } else { ProgressView() }
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Hike.ID.self) { id in
                if let hike = pack.hike(id) {
                    HikeView(hike: hike, pack: pack) {
                        (path, search) = ([], "")
                        findAnother()
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Trail, park or route")
        .task { await model.hurryRoutes() }
    }
}

extension OfflinePack {
    func hike(_ id: Hike.ID) -> Hike? { hikes.first { $0.id == id } }
}

private struct HikeRows: View {
    let hikes: [Nearby]
    let pack: OfflinePack

    var body: some View {
        ForEach(hikes) { near in
            NavigationLink(value: near.id) { HikeRow(near: near, pack: pack) }
                .buttonStyle(.plain)
            Rectangle().fill(.rule).frame(height: 1)
        }
    }
}

private struct HikeRow: View {
    let near: Nearby
    let pack: OfflinePack
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let hike = near.hike
        HStack(spacing: 12) {
            if !textSize.isAccessibilitySize {
                SmallMap(subject: .hike(hike), pack: pack)
                    .frame(width: SmallMaps.row.width, height: SmallMaps.row.height)
                    .clipShape(.rect(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(hike.name).font(.heading).foregroundStyle(.ink)
                Text(hike.summary).fontWeight(.semibold).foregroundStyle(.ink)
                Text(near.away.map { $0 <= HikeView.there ? "You’re here" : "\(Units.far($0)) away" } ?? hike.place)
                    .foregroundStyle(.soft)
                NoticeFlag(notice: NoticeText(hike))
            }
            .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 13)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The word and sign for a closure, as in a list.
struct NoticeFlag: View {
    let notice: NoticeText

    var body: some View {
        if let brief = notice.brief {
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 13)
        .background(notice.ground)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notice")
    }
}

struct NoticeSign: View {
    let notice: NoticeText
    @ScaledMetric private var size = 20

    var body: some View {
        if let mark = notice.mark {
            Text(mark)
                .font(.custom("NationalPark-ExtraBold", size: 14, relativeTo: .body)).foregroundStyle(.paper)
                .frame(width: size, height: size)
                .background(notice.color, in: .rect(cornerRadius: 6))
                .accessibilityHidden(true)
        } else if notice.tone == .stop {
            Sign.closed.image.frame(width: size + 2, height: size + 2).foregroundStyle(notice.color)
        }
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
