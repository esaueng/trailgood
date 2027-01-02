import SwiftUI
import TrailKit

/// One trail before the hike: whether something is closed, how long it takes, and how to get there.
struct HikeView: View {
    let id: Hike.ID
    let edition: Edition
    /// All of it, a moment after its outline is on screen. From which edition, as a newer one can have other closures.
    @State private var full: (hike: Hike, closedByOthers: [[Coordinate]], edition: Int)?
    /// As it was last, for when a newer edition no longer has it.
    @State private var last: Hike?
    /// The rest of it can't be read, so there is only the outline.
    @State private var hasOnlyOutline = false

    var body: some View {
        let known = full.flatMap { $0.edition == edition.number ? $0 : nil }
        Group {
            // One view for both, so that nothing jumps when the rest of it comes.
            if let hike = known?.hike ?? edition.outline(id) ?? last {
                HikePage(
                    hike: hike, edition: edition, isOnMap: !hike.isOutline || hasOnlyOutline,
                    closedByOthers: known?.closedByOthers ?? [])
            }
        }
        .task(id: edition.number) {
            last = edition.outline(id) ?? last
            #if DEBUG
                // A UI test leaves the page before that.
                try? await Task.sleep(for: .seconds(UserDefaults.standard.double(forKey: "trailWait")))
            #endif
            await lookUp {
                guard let hike = try? await edition.hike(id) else { return nil }
                return (hike, await edition.closedByOthers(on: hike), edition.number)
            } then: { (new: (Hike, [[Coordinate]], Int)?) in
                if let new { full = new } else { hasOnlyOutline = true }
            }
        }
    }
}

private struct HikePage: View {
    /// In outline at first: then it says less, and can't be started.
    let hike: Hike
    let edition: Edition
    /// Until all of it is there it looks like the other trails on the map. Its outline would lie beside the path.
    let isOnMap: Bool
    /// Where another trail on the same path is closed.
    let closedByOthers: [[Coordinate]]
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    /// The place under the finger on the elevation.
    @State private var spot: Coordinate?
    /// Of other hikers.
    @State private var photos: [PlacedPhoto] = []
    @State private var photo: OpenTrailPhoto?

    var body: some View {
        SheetPage {
            PageTitle(title: hike.name, text: whereText) {
                StarButton(favorite: .trail(hike.id))
                ShareTrail(hike: hike)
            }
            TrailNumbers(hike: hike, pace: model.paces.pace).padding(.top, 12).padding(.bottom, 14)
        } content: {
            NoticeBlock(notice: NoticeText(hike)).padding(.bottom, 10)
            if let land = LandText(hike) { LandBlock(land: land).padding(.bottom, 10) }
            if !hike.isOutline { HikeCautions(hike: hike, time: time) }
            Spacer(minLength: 4)
            MissingMaps(regions: regions)
            if !hike.isOutline {
                agencies
                ElevationBlock(hike: hike, spot: $spot)
                TrailWeather(hike: hike, time: time?.time)
                DaylightBlock(hike: hike, time: time, isToldAbove: hike.access.status != .closed)
                TrailPhotosBlock(trail: hike.name, photos: photos) { photo = OpenTrailPhoto(id: $0) }
                HikerRoutesBlock(hike: hike)
                facts
                if !hike.issues.isEmpty {
                    PageBlock("What doesn’t fit") {
                        ForEach(hike.issues, id: \.self) { Text($0).foregroundStyle(.ink) }
                    }
                }
                PageBlock("Sources") { Text(hike.sources.formatted(.list(type: .and))).foregroundStyle(.ink) }
            }
        } buttons: {
            StartDock(hike: hike, notice: NoticeText(hike), regions: regions)
        }
        .onMap(
            MapScene(
                trails: .init(without: isOnMap ? [hike.id] : []),
                walk: isOnMap ? MapScene.Walk(hike: hike, closedByOthers: closedByOthers) : nil,
                trailPhotos: photos.isEmpty ? nil : .init(photos: photos), spot: spot,
                label: mapLabel + TrailPhotoWords.onMap(photos.count)),
            MapArea(around: hike.lines.joined()).map(MapCamera.around) ?? .free
        )
        .trailPhotos(on: hike, $photos, open: $photo)
        .task(id: isOpen) { if isOpen { await model.whereabouts.keepLooking() } }
    }

    private var regions: Set<Region.ID> { Set([hike.region].compactMap(\.self)) }
    private var time: TimeForecast? { hike.walk.flatMap { model.paces.pace.forecast(for: $0) } }
    private var away: Double? { model.whereabouts.place.map(hike.distance) }

    private var whereText: String {
        guard let away else { return hike.place }
        return "\(hike.place), \(away <= Hike.there ? "you’re here" : "\(Units.far(away)) away")"
    }

    private var mapLabel: String {
        let closed =
            hike.access.status == .closed
            ? "All of it is closed. "
            : hike.lines(.closed).isEmpty
                ? "" : "A part of it is closed\(hike.lines(.reroute).isEmpty ? "" : ", with a signed way around it"). "
        return "\(closed)Map of \(hike.name)"
    }

    private var facts: some View {
        PageBlock("Good to know") {
            if hike.walk?.kind == .around {
                Text("The map shows all trails here alike, so follow the signs.").foregroundStyle(.ink)
            }
            if let apart = hike.endsApart, hike.walk != nil {
                Text("The two ends are about \(Units.short(apart)) apart, which the length leaves out.")
                    .foregroundStyle(.ink)
            }
            Fact("Path", hike.surfaceText)
            if hike.walk != nil, hike.trailMiles > (hike.walk?.miles ?? 0) * 1.3 {
                Fact("All trails here", Units.long(miles: hike.trailMiles))
            }
            // Of trails without one walk to give it for, so it isn't among the three numbers.
            if hike.walk == nil, let climb = hike.climbFeet { Fact("Climb", "About \(Units.height(feet: climb))") }
            Fact(
                "Parking",
                hike.parking.isEmpty
                    ? "None on our map" : hike.parking.lazy.compactMap(\.name).first ?? "Yes, on the map")
            ForEach(hike.seasons, id: \.self) { Fact("Season", "\(Units.day($0.from)) to \(Units.day($0.to))") }
            Fact("Dogs", hike.dogs ?? "Not known")
            Fact("Map", hike.confidenceText)
        }
    }

    /// What is closed in their own words, such as until when: near the top, as it can decide whether to go.
    private var agencies: some View {
        ForEach(Hike.Access.Agency.allCases, id: \.self) { agency in
            let notes = hike.access.notes(of: agency)
            if !notes.isEmpty {
                PageBlock("What the \(agency == .dnr ? "DNR" : agency.rawValue) says") {
                    ForEach(notes, id: \.self) { Text($0).foregroundStyle(.ink) }
                }
            }
        }
    }
}

/// How long it takes, how far it is and how much it goes up. What nobody knows says so.
struct TrailNumbers: View {
    let hike: Hike
    let pace: PersonalPace

    var body: some View {
        let walk = hike.walk
        ThreeFigures {
            if let walk, let time = pace.forecast(for: walk) {
                Figure(
                    value: Units.duration(hours: time.time / 3600),
                    name: pace.about(isLevel: walk.climbFeet == nil))
            } else {
                Figure(value: "Not known", name: "how long", isKnown: false)
            }
            if let walk {
                Figure(
                    value: Units.long(miles: walk.miles),
                    name: walk.kind == .around ? "around the outside" : walk.kindText)
            } else if hike.shape == .oneWay {
                Figure(value: Units.long(miles: hike.walkMiles ?? hike.trailMiles), name: "one way")
            } else {
                Figure(value: Units.long(miles: hike.trailMiles), name: "of trails")
            }
            if let climb = walk?.climbFeet {
                Figure(
                    value: climb < 30 ? "Flat" : Units.height(feet: climb),
                    name: climb < 30 ? "hardly any climb" : "up in all")
            } else {
                Figure(value: "Not known", name: "up in all", isKnown: false)
            }
        }
    }
}

/// Three numbers over all of the width, or one under the other with large text.
struct ThreeFigures<Content: View>: View {
    @ViewBuilder var figures: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) { figures }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // No number is broken in two while there is a way around it.
            ViewThatFits(in: .horizontal) {
                row.environment(\.isFigureWhole, true)
                row
            }
        }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group(subviews: figures) { all in
                ForEach(all) { figure in
                    figure
                    if figure.id != all.last?.id { Spacer(minLength: 0) }
                }
            }
        }
    }
}

/// A part of a page under a line, with its heading.
struct PageBlock<Aside: View, Content: View>: View {
    let title: String
    @ViewBuilder var aside: Aside
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.rule).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    heading
                    Spacer(minLength: 8)
                    aside
                }
                VStack(alignment: .leading, spacing: 2) {
                    heading
                    aside
                }
            }
            .padding(.top, 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 18)
    }

    private var heading: some View {
        Text(title).font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
    }
}

extension PageBlock where Aside == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, aside: { EmptyView() }, content: content)
    }
}

/// A line of facts: what it is, and what is known of it.
struct Fact: View {
    let name: String
    let value: String
    @Environment(\.dynamicTypeSize) private var textSize

    init(_ name: String, _ value: String) { (self.name, self.value) = (name, value) }

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading) { texts }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 16) { texts }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var texts: some View {
        Text(name).foregroundStyle(.soft).frame(width: textSize.isAccessibilitySize ? nil : 112, alignment: .leading)
        Text(value).fontWeight(.semibold).foregroundStyle(.ink)
    }
}
