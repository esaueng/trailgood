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

    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var filter: Filter?
    @State private var path: [Hike] = []
    @State private var draft: RouteDraft?

    var body: some View {
        let place = model.whereabouts.place
        let hikes = pack.hikes.sorted(from: place).filter { filter?.shows($0.hike) ?? true }
        NavigationStack(path: $path) {
            GeometryReader { space in
                // Large words need the room more than the map.
                let high = space.size.height * (textSize.isAccessibilitySize ? 0.22 : 0.41)
                VStack(spacing: -26) {
                    AreaMapView(
                        hikes: hikes.map(\.hike), pack: pack, place: place,
                        insets: UIEdgeInsets(top: space.safeAreaInsets.top + 20, left: 34, bottom: 52, right: 34)
                    ) { path = [$0] }
                    .overlay(alignment: .bottomTrailing) { MapCredit().padding(.bottom, 26) }
                    .overlay(alignment: .top) { UnderClock(height: space.safeAreaInsets.top) }
                    .frame(height: high + 26 + space.safeAreaInsets.top)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Map of the hikes. They are all in the list below.")
                    .overlay(alignment: .topTrailing) {
                        Button("Build a route") { draft = RouteDraft() }.buttonStyle(OnMapButton())
                            .padding(.trailing, 12).padding(.top, space.safeAreaInsets.top + 4)
                    }
                    list(hikes)
                        .contentMargins(.bottom, space.safeAreaInsets.bottom, for: .scrollContent)
                        .background(.paper, in: .rect(topLeadingRadius: 26, topTrailingRadius: 26))
                        .clipShape(.rect(topLeadingRadius: 26, topTrailingRadius: 26))
                }
                // The list goes on under the tabs.
                .ignoresSafeArea()
            }
            .background(.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Find")
            .navigationDestination(for: Hike.self) { HikeView(hike: $0, pack: pack) { path = [] } }
        }
        .buildsRoute($draft)
    }

    private func list(_ hikes: [Nearby]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) { heading }.padding(.top, 20)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips }
                    VStack(alignment: .leading, spacing: 8) { chips }
                }
                .padding(.top, 12).padding(.bottom, 4)
                if hikes.isEmpty {
                    Text("None of the hikes here fit that.").foregroundStyle(.ink).padding(.vertical, 20)
                }
                HikeRows(hikes: hikes, pack: pack)
            }
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder private var heading: some View {
        let whereabouts = model.whereabouts
        HStack(alignment: .top) {
            Text(whereabouts.place == nil ? "Hikes" : "Hikes near you")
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
        if whereabouts.place != nil {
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

/// All hikes by name or park, and the hiker's own routes.
struct SearchView: View {
    let pack: OfflinePack
    let findAnother: () -> Void
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var path: [Hike] = []

    var body: some View {
        let hikes = pack.hikes.sorted(from: model.whereabouts.place).filter {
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
            .background(.paper)
            .overlay {
                if isEmpty {
                    if model.hasReadRoutes { ContentUnavailableView.search(text: search) } else { ProgressView() }
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Hike.self) {
                HikeView(hike: $0, pack: pack) {
                    (path, search) = ([], "")
                    findAnother()
                }
            }
        }
        .searchable(text: $search, prompt: "Hike, park or route")
    }
}

struct Nearby: Identifiable {
    let hike: Hike
    /// In a straight line, m.
    let away: Double?

    var id: Hike.ID { hike.id }
}

extension [Hike] {
    /// The nearest first, or by name when the app doesn't know where the hiker is.
    func sorted(from place: Coordinate?) -> [Nearby] {
        guard let place else {
            return sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map {
                Nearby(hike: $0, away: nil)
            }
        }
        return map { Nearby(hike: $0, away: $0.distance(from: place)) }.sorted { ($0.away ?? 0) < ($1.away ?? 0) }
    }
}

private struct HikeRows: View {
    let hikes: [Nearby]
    let pack: OfflinePack

    var body: some View {
        ForEach(hikes) { near in
            NavigationLink(value: near.hike) { HikeRow(near: near, pack: pack) }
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
                SmallMap(hike: hike, pack: pack).frame(width: 68, height: 68).clipShape(.rect(cornerRadius: 16))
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
