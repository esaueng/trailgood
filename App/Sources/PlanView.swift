import SwiftUI
import TrailKit

/// Where a hike is planned: a route to draw, the favorites, and the routes of the hiker's own.
struct PlanView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.sheetRoom) private var room
    @Environment(\.isOpen) private var isOpen
    @State private var picksFile = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Plan").font(.pageName).foregroundStyle(.ink).accessibilityAddTraits(.isHeader).padding(.top, 2)
                draw.padding(.top, 12)
                heading("Favorites")
                favorites
                // Not when all of them are favorites.
                if model.routes.isEmpty || !others.isEmpty {
                    heading(others.count < model.routes.count ? "Your other routes" : "Your routes")
                    routes
                }
                Button {
                    picksFile = true
                } label: {
                    Text("Open a route from a file").font(.button).foregroundStyle(.lake).frame(minHeight: 48)
                }
                .buttonStyle(WordsButton()).padding(.top, 14)
                if !model.routes.isEmpty || !model.favorites.isEmpty { SmallMapsCredit() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .accessibilityHidden(!isOpen)
        }
        .contentMargins(.bottom, room.bar + 16, for: .scrollContent)
        .onMap(
            MapScene(
                routes: model.routes.filter(\.isReady).map(\.route.line),
                routeDots: model.routes.filter(\.isReady).flatMap { $0.onPrivateLand + $0.own },
                label: "Map of the trails and your routes. Your routes are all in the list below.")
        )
        .task { await model.hurryRoutes() }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.gpx, .xml]) { result in
            if case .success(let url) = result { Task { await model.open(url) } }
        }
    }

    private var draw: some View {
        Button {
            model.draw()
        } label: {
            HStack(spacing: 14) {
                Image("plan").resizable().frame(width: 46, height: 46).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Draw a route").font(.custom("NationalPark-ExtraBold", size: 22, relativeTo: .title2))
                    Text("Tap where you want to go. It follows the trails.").font(.callout)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.onLake)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(.lake, in: .rect(cornerRadius: 24))
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(WordsButton())
        .accessibilityElement(children: .combine)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.heading).foregroundStyle(.soft).accessibilityAddTraits(.isHeader).padding(.top, 24)
    }

    private enum Starred: Identifiable {
        case trail(Hike)
        case route(RoutePlan)

        var id: Favorite {
            switch self {
            case .trail(let hike): .trail(hike.id)
            case .route(let plan): .route(plan.id)
            }
        }
        var regions: Set<Region.ID> {
            switch self {
            case .trail(let hike): Set([hike.region].compactMap(\.self))
            case .route(let plan): plan.regions
            }
        }
    }

    /// The favorites that are there today: a trail can be gone from the newest data, and come back.
    private var starred: [Starred] {
        model.favorites.compactMap { favorite in
            switch favorite {
            case .trail(let id): edition.outline(id).map(Starred.trail)
            case .route(let id): model.routes.first { $0.id == id }.map(Starred.route)
            }
        }
    }

    @ViewBuilder private var favorites: some View {
        let starred = starred
        // Until the routes are read, one of them can be missing here.
        if starred.isEmpty, model.hasReadRoutes || model.favorites.isEmpty {
            Text("Tap the star on the page of a trail or a route to find it here.").foregroundStyle(.ink)
                .padding(.top, 6)
        }
        offer(for: starred)
        ForEach(starred) { favorite in
            switch favorite {
            case .trail(let hike): HikeRows(hikes: [Nearby(hike: hike, away: nil)], edition: edition)
            case .route(let plan): row(plan)
            }
        }
    }

    /// The routes without a star.
    private var others: [RoutePlan] { model.routes.filter { !model.favorites.contains(.route($0.id)) } }

    @ViewBuilder private var routes: some View {
        if !model.hasReadRoutes {
            ProgressView().padding(.top, 8)
        } else if model.routes.isEmpty {
            Text("A route you save shows up here.").foregroundStyle(.ink).padding(.top, 6)
        }
        ForEach(others) { row($0) }
    }

    @ViewBuilder private func row(_ plan: RoutePlan) -> some View {
        Button {
            model.frame.open(.route(plan.id))
        } label: {
            RouteRow(plan: plan, edition: edition)
        }
        .buttonStyle(.plain)
        Rectangle().fill(.rule).frame(height: 1)
    }

    /// In time, as on the way to a trail there may be no signal.
    @ViewBuilder private func offer(for favorites: [Starred]) -> some View {
        let missing = Set(model.maps.missing(favorites.reduce(into: []) { $0.formUnion($1.regions) }).map(\.id))
        let count = favorites.count { !$0.regions.isDisjoint(with: missing) }
        if count > 0 {
            Text(
                count == 1
                    ? "One favorite has no map yet. Get it while you have a signal."
                    : "\(count) favorites have no map yet. Get them while you have a signal."
            )
            .foregroundStyle(.ink).padding(.top, 6).padding(.bottom, 10)
            MissingMaps(regions: missing)
        }
    }
}
