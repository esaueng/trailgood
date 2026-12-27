import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// A route: whether it can be walked today, how long it is, and what to do with it. Saved, or just opened from a file.
struct RouteView: View {
    let plan: RoutePlan
    let edition: Edition
    /// Opened from a file and not saved. `hasMore` when the file has other lines too.
    var opened: AppModel.Opened?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var draft: RouteDraft?
    @State private var asksToDelete = false
    @State private var asksForName = false
    @State private var shares = false
    @State private var name = ""
    @State private var saved: Route.ID?

    private var isSaved: Bool { opened == nil }

    var body: some View {
        GeometryReader { space in
            Group {
                if textSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 0) {
                            map(space, share: 0.2).allowsHitTesting(false)
                            MissingMaps(regions: plan.regions)
                            words
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        map(space, share: 0.4)
                        ScrollView {
                            MissingMaps(regions: plan.regions)
                            words
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) { dock }
        .toolbar {
            if isSaved, plan.isReady {
                Button("Share", systemImage: "square.and.arrow.up") { shares = true }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.whereabouts.keepLooking() }
        .buildsRoute($draft)
        .sheet(isPresented: $asksToDelete) { deleteSheet }
        .sheet(isPresented: $asksForName) {
            if let saved { model.show(.route(saved)) }
            saved = nil
        } content: {
            nameSheet
        }
        .sheet(isPresented: $shares) { shareSheet }
    }

    private func map(_ space: GeometryProxy, share: Double) -> some View {
        HikeMapView(
            hike: plan.hike, ground: model.maps.ground(for: plan.regions, in: edition), plan: plan,
            place: model.whereabouts.place,
            insets: UIEdgeInsets(top: space.safeAreaInsets.top - 20, left: 36, bottom: 44, right: 36)
        )
        // A changed route is a new map: its lines are drawn once.
        .id(plan.route.line)
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .overlay(alignment: .top) { UnderClock(height: space.safeAreaInsets.top - 44) }
        .frame(height: space.size.height * share + space.safeAreaInsets.top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(plan.closed.isEmpty ? "" : "A part of it is closed. ")Map of \(plan.route.name)")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.route.name).font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Text(whereText).foregroundStyle(.soft)
            }
            .padding(.horizontal, 18).padding(.top, 18)
            NoticeBlock(notice: NoticeText(plan)).padding(.top, 14)
            VStack(alignment: .leading, spacing: 18) {
                RouteFigures(route: plan.route, hasTime: plan.unknown.isEmpty)
                ForEach(notes, id: \.self) { Text($0).foregroundStyle(.ink) }
                if isSaved {
                    Flow(spacing: 8) {
                        // Otherwise it is the main button.
                        if plan.isReady { Button("Change the route") { change() }.buttonStyle(ChipButton()) }
                        Button("Rename") {
                            name = plan.route.name
                            asksForName = true
                        }
                        .buttonStyle(ChipButton())
                    }
                    Button("Delete this route") { asksToDelete = true }.buttonStyle(QuietButton(color: .stop))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var whereText: String {
        let trails = plan.along.map(\.name).formatted(.list(type: .and))
        guard let place = model.whereabouts.place, plan.isReady else { return trails }
        let away = plan.hike.distance(from: place)
        return "\(trails), \(away <= HikeView.there ? "you’re here" : "\(Units.far(away)) away")"
    }

    private var notes: [String] {
        var notes = isSaved || !plan.isReady ? [] : ["This route is from a file. Save it to keep it and hike it."]
        if !plan.ends.isEmpty {
            notes.append(
                "\(Units.short(plan.endsLength)) at its ends isn’t on a trail we know, so the route leaves that out.")
        }
        if opened?.hasMore == true { notes.append("The file has more than one line. This is the longest.") }
        return notes
    }

    // MARK: Buttons

    @ViewBuilder private var dock: some View {
        if !plan.isReady {
            Dock {
                if plan.unplaced.isEmpty, !plan.known.isEmpty {
                    Button(isSaved || !plan.closed.isEmpty ? "Change the route" : "Build on what fits") { change() }
                        .buttonStyle(.main)
                } else {
                    Button("Build another route") { draft = RouteDraft() }.buttonStyle(.main)
                }
            }
        } else if isSaved {
            StartDock(hike: plan.hike, notice: NoticeText(plan), regions: plan.regions) { model.screen = .find }
        } else {
            Dock {
                Button("Save route") {
                    name = plan.route.name
                    asksForName = true
                }
                .buttonStyle(.main)
            }
        }
    }

    private func change() { draft = RouteDraft(hike: plan.along.first, plan: plan, isSaved: isSaved) }

    private var nameSheet: some View {
        NameSheet(title: "Name your route", name: $name) {
            // Renamed, the line stays as it was saved: only the hiker changes that.
            var route = model.savedRoute(plan.id) ?? plan.route
            route.name = Route.clean(name)
            Task {
                if await model.save(route) { saved = route.id }
                asksForName = false
            }
        }
    }

    private var deleteSheet: some View {
        AskSheet(
            title: "Delete this route?",
            texts: [
                "\(plan.route.name), \(Units.long(plan.route.length)). You can’t undo this. Hikes you did on it stay."
            ]
        ) {
            Button("Delete") {
                asksToDelete = false
                model.delete(plan.route)
            }
            .buttonStyle(OutlineButton(color: .stop))
            Button("Keep it") { asksToDelete = false }.buttonStyle(.main)
        }
    }

    private var shareSheet: some View {
        AskSheet(
            title: "Share this route",
            texts: [
                "You send a file with the route’s name, “\(plan.route.name)”, and its line on the map.",
                "Nothing in it is about you: not who you are, not when you made it, and not where you are.",
                "TrailGood opens it, and so do other hiking apps. It’s a GPX file.",
            ]
        ) {
            ShareLink(item: SharedRoute(route: plan.route), preview: SharePreview("\(plan.route.name).gpx")) {
                Text("Share the file")
            }
            .buttonStyle(.main)
            Button("Not now") { shares = false }.buttonStyle(.quiet)
        }
    }
}

/// The route as a GPX file, made when it is shared.
struct SharedRoute: Transferable {
    static let folder = URL.temporaryDirectory.appending(path: "Shared", directoryHint: .isDirectory)
    let route: Route

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { shared in
            // A folder of its own, so that two routes of the same name don't meet.
            let folder = Self.folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = shared.route.name.replacing("/", with: "-").replacing(":", with: "-")
            let url = folder.appending(path: "\(name).gpx")
            try Data(RouteFile.string(shared.route).utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// A saved route in a list.
struct RouteRow: View {
    let plan: RoutePlan
    let edition: Edition
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            if !textSize.isAccessibilitySize {
                SmallMap(subject: .route(plan), edition: edition)
                    .frame(width: SmallMaps.row.width, height: SmallMaps.row.height)
                    .clipShape(.rect(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.route.name).font(.heading).foregroundStyle(.ink)
                Text(plan.route.summary).fontWeight(.semibold).foregroundStyle(.ink)
                NoticeFlag(notice: NoticeText(plan))
            }
            .font(.callout).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 13)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension UTType {
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}
