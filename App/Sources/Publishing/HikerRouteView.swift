import SwiftUI
import TrailKit

/// A route of another hiker, checked against the closures on this iPhone each time it is opened.
struct HikerRouteView: View {
    let id: PublishedRoute.ID
    let edition: Edition
    @Environment(AppModel.self) private var model
    /// A newer list can come without it while it is open.
    @State private var route: PublishedRoute?
    @State private var plan: RoutePlan?

    var body: some View {
        Group {
            if let plan, let route {
                RouteView(plan: plan, edition: edition, published: route)
            } else if let route = route ?? model.hikers.others[id] {
                SheetPage {
                    PageTitle(title: route.name, text: "Route from a hiker")
                    ProgressView().padding(.vertical, 24).accessibilityLabel("Looking at the trails")
                } content: {
                }
                .onMap(MapScene())
            } else {
                // Opened a moment before it was taken back.
                SheetPage {
                    PageTitle(title: "This route is gone", text: "It was taken back.")
                } content: {
                }
                .onMap(MapScene())
            }
        }
        .task(id: edition.number) {
            route = model.hikers.others[id] ?? route
            guard let line = route?.route else { return }
            let now = await model.plan(line)
            if !Task.isCancelled { plan = now }
        }
    }
}

/// Above all else on the page of such a route, so that nobody takes it for one of our trails.
struct FromHikerBlock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "person.fill").font(.system(size: 16, weight: .semibold)).accessibilityHidden(true)
                Text("From a hiker").font(.heading)
            }
            Text("Not one of our trails. We looked at its name and its line, and haven’t walked it.")
        }
        .font(.callout).foregroundStyle(.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.mist, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine).accessibilityIdentifier("from-a-hiker")
    }
}

/// Asks what is wrong with it.
struct ReportSheet: View {
    let name: String
    let report: (RouteReport) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AskSheet(
            title: "Report this route?",
            texts: [
                "\(name) goes from this iPhone at once. A person at TrailGood looks at your report. It doesn’t say who you are."
            ]
        ) {
            ForEach(RouteReport.allCases, id: \.self) { reason in
                Button(reason.words) { report(reason) }.buttonStyle(.outline)
            }
            Button("Don’t report it") { dismiss() }.buttonStyle(.quiet)
        }
    }
}

/// Routes of others in a list.
struct HikerRouteLines: View {
    let routes: [PublishedRoute]
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsList {
            ForEach(routes) { route in
                Button {
                    model.frame.open(.hikerRoute(route.id))
                } label: {
                    HStack(spacing: 10) {
                        LineFace(
                            sign: "person", name: route.name,
                            text: "From a hiker, \(Units.long(Double(route.length)))")
                        Image(systemName: "chevron.forward").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.lake).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(WordsButton())
            }
        }
    }
}

/// On the page of a trail: those that go along it.
struct HikerRoutesBlock: View {
    private static let most = 5

    let hike: Hike
    @Environment(AppModel.self) private var model
    @State private var found: [PublishedRoute] = []
    @State private var showsAll = false

    private struct Wish: Equatable {
        var hike: Hike.ID
        var routes: Int
        var mine: Int
    }

    var body: some View {
        // Something has to be there for the task.
        VStack(alignment: .leading, spacing: 0) {
            if !found.isEmpty {
                PageBlock("Routes from hikers") {
                    HikerRouteLines(routes: showsAll ? found : Array(found.prefix(Self.most)))
                    if found.count > Self.most, !showsAll {
                        Button("Show all \(found.count)") { showsAll = true }.buttonStyle(ChipButton())
                    }
                }
            }
        }
        .task(id: Wish(hike: hike.id, routes: model.hikers.others.all.count, mine: model.hikers.mine.count)) {
            guard model.hikers.isOffered else { return }
            let new = await model.hikers.others.along(hike).filter { !model.hikers.isMine($0.id) }
            if !Task.isCancelled { found = new }
        }
    }
}

/// In Find: a quiet line to the page with them, and with a word only when one of them has it.
struct HikerRoutesLine: View {
    let word: String
    @Environment(AppModel.self) private var model

    var body: some View {
        // A few thousand names, and only while somebody looks for one.
        let count = model.hikers.others.all.count {
            (word.isEmpty || $0.published.name.localizedStandardContains(word)) && !model.hikers.isMine($0.id)
        }
        if count > 0 {
            SettingsList {
                PageLine(
                    "Routes from hikers", word.isEmpty ? nil : count.formatted(), sign: "person.2",
                    page: .hikerRoutes(word), at: .tall)
            }
            .padding(.vertical, 12)
        }
    }
}

/// Those with a word in their name, or all, the nearest first.
struct HikerRoutesView: View {
    /// More than anybody reads, and few enough to be there at once.
    private static let most = 60

    let word: String
    @Environment(AppModel.self) private var model
    @State private var found: [PublishedRoute]?
    /// The page keeps its order while the map or the hiker moves.
    @State private var place: Coordinate?
    /// Without the hiker's place it goes by the map.
    @State private var order = ""

    var body: some View {
        SheetPage {
            PageTitle(title: "Routes from hikers", text: word.isEmpty ? order : "With “\(word)” in the name")
        } content: {
            Text(
                "Hikers made these. They aren’t our trails. Each is checked against the closures we know when you open it."
            )
            .foregroundStyle(.ink).padding(.vertical, 10)
            if let found {
                if found.isEmpty { Text("There are none now.").foregroundStyle(.ink).padding(.vertical, 8) }
                HikerRouteLines(routes: Array(found.prefix(Self.most)))
                if found.count > Self.most {
                    SmallPrint(
                        "These are the first \(Self.most) of \(found.count.formatted()). Look for a name in Find, or on the page of a trail."
                    )
                }
            }
        }
        .onMap(MapScene())
        .task(id: model.hikers.others.all.count) {
            if place == nil {
                place = model.whereabouts.place
                order = "The nearest first"
            }
            if place == nil {
                place = model.frame.map.sight?.view.middle
                order = place == nil ? "By name" : "The nearest to the middle of the map first"
            }
            let new = await model.hikers.others.find(word, from: place).filter { !model.hikers.isMine($0.id) }
            if !Task.isCancelled { found = new }
        }
    }
}
