import SwiftUI
import TrailKit

/// Where a hike is planned: a route to draw, the saved ones, and the trails kept for later.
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
                heading("Your routes")
                routes
                heading("Trails for later")
                later
                Button {
                    picksFile = true
                } label: {
                    Text("Open a route from a file").font(.button).foregroundStyle(.lake).frame(minHeight: 48)
                }
                .buttonStyle(WordsButton()).padding(.top, 14)
                if !model.routes.isEmpty || !model.later.isEmpty { SmallMapsCredit() }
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

    @ViewBuilder private var routes: some View {
        if !model.hasReadRoutes {
            ProgressView().padding(.top, 8)
        } else if model.routes.isEmpty {
            Text("A route you save shows up here.").foregroundStyle(.ink).padding(.top, 6)
        }
        ForEach(model.routes) { plan in
            Button {
                model.frame.open(.route(plan.id))
            } label: {
                RouteRow(plan: plan, edition: edition)
            }
            .buttonStyle(.plain)
            Rectangle().fill(.rule).frame(height: 1)
        }
    }

    @ViewBuilder private var later: some View {
        let hikes = model.later.compactMap(edition.outline)
        if hikes.isEmpty {
            Text("Tap the bookmark on a trail’s page to keep it here.").foregroundStyle(.ink).padding(.top, 6)
        }
        offer(for: hikes)
        HikeRows(hikes: hikes.map { Nearby(hike: $0, away: nil) }, edition: edition)
    }

    /// In time, as on the way to a trail there may be no signal.
    @ViewBuilder private func offer(for hikes: [Hike]) -> some View {
        let missing = Set(model.maps.missing(Set(hikes.compactMap(\.region))).map(\.id))
        let count = hikes.count { $0.region.map(missing.contains) ?? false }
        if count > 0 {
            Text(
                "\(count == 1 ? "One trail here has" : "\(count) trails here have") no map yet. Get it while you have a signal."
            )
            .foregroundStyle(.ink).padding(.top, 6).padding(.bottom, 10)
            MissingMaps(regions: missing)
        }
    }
}
