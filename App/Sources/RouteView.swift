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
    @Environment(\.isOpen) private var isOpen
    @State private var asksToDelete = false
    @State private var asksForName = false
    @State private var shares = false
    @State private var name = ""
    @State private var saved: Route.ID?
    /// The place under the finger on the elevation.
    @State private var spot: Coordinate?

    private var isSaved: Bool { opened == nil }

    var body: some View {
        let time = plan.time(for: model.paces.pace)
        SheetPage {
            PageTitle(title: plan.route.name, text: whereText)
            RouteNumbers(
                length: plan.route.length, shape: plan.route.shape, climb: plan.climb, hasTime: plan.unknown.isEmpty
            )
            .padding(.top, 12).padding(.bottom, 14)
        } content: {
            NoticeBlock(notice: NoticeText(plan)).padding(.bottom, 10)
            if let own = OwnWayText(plan) {
                UnsureBlock(title: OwnWayText.title, text: own.text).padding(.bottom, 10)
                    .accessibilityIdentifier("own-way")
            }
            if let land = LandText(plan) { LandBlock(land: land).padding(.bottom, 10) }
            if plan.isReady { HikeCautions(hike: plan.hike, time: time) }
            Spacer(minLength: 4)
            MissingMaps(regions: plan.regions)
            if plan.isReady {
                ElevationBlock(hike: plan.hike, spot: $spot)
                TrailWeather(hike: plan.hike, time: time?.time)
                DaylightBlock(hike: plan.hike, time: time, isToldAbove: plan.hike.access.status != .closed)
            }
            facts
            if isSaved { changes }
        } buttons: {
            dock
        }
        .onMap(
            MapScene(
                trails: .init(without: Set(plan.along.map(\.id))), walk: MapScene.Walk(hike: plan.hike, plan: plan),
                spot: spot, label: "\(plan.closed.isEmpty ? "" : "A part of it is closed. ")Map of \(plan.route.name)"),
            MapArea(around: plan.route.line).map(MapCamera.around) ?? .free
        )
        .task(id: isOpen) { if isOpen { await model.whereabouts.keepLooking() } }
        .sheet(isPresented: $asksToDelete) { deleteSheet }
        .sheet(isPresented: $asksForName) {
            if let saved { model.show(saved) }
            saved = nil
        } content: {
            nameSheet
        }
        .sheet(isPresented: $shares) { shareSheet }
    }

    private var whereText: String {
        let what = isSaved ? "Your route" : "From a file, not saved yet"
        guard let place = model.whereabouts.place, plan.isReady else { return what }
        let away = plan.hike.distance(from: place)
        return "\(what), \(away <= Hike.there ? "you’re here" : "\(Units.far(away)) away")"
    }

    // MARK: What is known of it

    @ViewBuilder private var facts: some View {
        let notes = notes
        let made = plan.route.walkedOn.flatMap { hike in model.recordings.first { $0.id == hike } }
        if !plan.along.isEmpty || !notes.isEmpty || !plan.own.isEmpty {
            PageBlock("This route") {
                if let made {
                    Fact("Made from", "Your hike on \(Units.day(Date(timeIntervalSince1970: made.startedAt)))")
                }
                if !plan.along.isEmpty { Fact("Along", plan.along.map(\.name).formatted(.list(type: .and))) }
                if plan.isReady {
                    if plan.route.shape == .oneWay, let start = plan.route.line.first, let end = plan.route.line.last {
                        Fact("Ends", "\(Units.short(start.distance(to: end))) from where it starts")
                    }
                    Fact(
                        "Parking",
                        plan.hike.parking.isEmpty
                            ? "None on our map" : plan.hike.parking.lazy.compactMap(\.name).first ?? "Yes, on the map")
                }
                ForEach(notes, id: \.self) { Text($0).foregroundStyle(.ink) }
            }
        }
    }

    private var notes: [String] {
        var notes: [String] = []
        if !plan.ends.isEmpty {
            notes.append(
                "\(Units.short(plan.endsLength)) at its ends isn’t on a trail we know, so the route leaves that out.")
        }
        if opened?.hasMore == true { notes.append("The file has more than one line. This is the longest.") }
        return notes
    }

    // MARK: What to do with it

    private var changes: some View {
        VStack(spacing: 0) {
            // Otherwise it is the main button. On the hiker's own way there is no trail to draw along.
            if plan.isReady, plan.own.isEmpty {
                row("Change the route", "point.topleft.down.to.point.bottomright.curvepath") { change() }
            }
            row("Rename", "pencil") {
                name = plan.route.name
                asksForName = true
            }
            if plan.isReady { row("Share this route", "square.and.arrow.up") { shares = true } }
            row("Delete this route", "trash", color: .stop) { asksToDelete = true }
        }
    }

    private func row(_ text: String, _ sign: String, color: Color = .lake, act: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(.rule).frame(height: 1)
            Button(action: act) {
                HStack(spacing: 14) {
                    Image(systemName: sign).font(.system(size: 18, weight: .semibold)).frame(width: 26)
                        .accessibilityHidden(true)
                    Text(text).font(.button).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(color).padding(.vertical, 6).frame(minHeight: 56)
            }
            .buttonStyle(WordsButton())
        }
    }

    // MARK: Buttons

    @ViewBuilder private var dock: some View {
        if !plan.isReady {
            if plan.unplaced.isEmpty, !plan.known.isEmpty, plan.own.isEmpty {
                Button(isSaved || !plan.closed.isEmpty ? "Change the route" : "Draw on from what fits") { change() }
                    .buttonStyle(.main)
            } else {
                Button("Draw another route") { model.draw() }.buttonStyle(.main)
            }
        } else if isSaved {
            StartDock(hike: plan.hike, notice: NoticeText(plan), regions: plan.regions)
        } else {
            Button("Save route") {
                name = plan.route.name
                asksForName = true
            }
            .buttonStyle(.main)
        }
    }

    private func change() { model.draw(changing: plan, isSaved: isSaved) }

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
                plan.route.walkedOn == nil
                    ? "Nothing in it is about you: not who you are, not when you made it, and not where you are."
                    : "The line is where you walked. If that begins at your home, whoever has the file can see where it is. The file doesn’t say who you are or when you were there.",
                plan.own.isEmpty
                    ? "TrailGood opens it, and so do other hiking apps. It’s a GPX file."
                    : "It’s a GPX file, for other hiking apps. TrailGood shows it to others too, but leads them only along trails we know.",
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

/// A saved route in a list. Like the row of a trail.
struct RouteRow: View {
    let plan: RoutePlan
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 14) {
            if !textSize.isAccessibilitySize {
                SmallMap(subject: .route(plan), edition: edition)
                    .frame(width: SmallMaps.row.width, height: SmallMaps.row.height)
                    .clipShape(.rect(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.route.name).font(.heading).foregroundStyle(.ink)
                Text(plan.lengthLine(for: model.paces.pace)).fontWeight(.semibold).foregroundStyle(.ink)
                Text(plan.kindLine).foregroundStyle(.soft)
                if let trails = plan.trailsLine { Text(trails).foregroundStyle(.soft) }
                NoticeFlag(notice: NoticeText(plan))
                if plan.hike.mayBePrivate != nil { LandFlag() }
            }
            .font(.callout).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension UTType {
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}
