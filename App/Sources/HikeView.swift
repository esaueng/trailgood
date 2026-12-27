import SwiftUI
import TrailKit

/// One hike before it starts: whether something is closed, how long it takes, and how to get there.
struct HikeView: View {
    let id: Hike.ID
    let edition: Edition
    let findAnother: () -> Void
    /// All of it, a moment after its outline is on screen. From which edition, as a newer one can have other closures.
    @State private var full: (hike: Hike, edition: Int)?
    /// As it was last, for when a newer edition no longer has it.
    @State private var last: Hike?

    /// No farther from the trail or its parking than this, m, the hiker is there.
    static let there = 400.0

    var body: some View {
        let known = full.flatMap { $0.edition == edition.number ? $0.hike : nil }
        Group {
            // One view for both, so that the map is only drawn once.
            if let hike = known ?? edition.outline(id) ?? last {
                HikePage(hike: hike, edition: edition, findAnother: findAnother)
            }
        }
        .task(id: edition.number) {
            last = edition.outline(id) ?? last
            if let hike = try? await edition.hike(id) { full = (hike, edition.number) }
        }
    }
}

private struct HikePage: View {
    /// In outline at first: then it says less, and can't be started.
    let hike: Hike
    let edition: Edition
    let findAnother: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var draft: RouteDraft?

    var body: some View {
        GeometryReader { space in
            Group {
                if textSize.isAccessibilitySize {
                    // The words need all the room, so the map scrolls away.
                    ScrollView {
                        VStack(spacing: 0) {
                            map(space, share: 0.2).allowsHitTesting(false)
                            MissingMaps(regions: regions)
                            words
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        map(space, share: 0.37)
                        ScrollView {
                            MissingMaps(regions: regions)
                            words
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StartDock(hike: hike, notice: NoticeText(hike), regions: regions, findAnother: findAnother)
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.whereabouts.keepLooking() }
        .buildsRoute($draft)
    }

    private var regions: Set<Region.ID> { Set([hike.region].compactMap(\.self)) }

    private func map(_ space: GeometryProxy, share: Double) -> some View {
        HikeMapView(
            hike: hike, ground: model.maps.ground(for: regions, in: edition), place: model.whereabouts.place,
            insets: UIEdgeInsets(top: space.safeAreaInsets.top - 20, left: 36, bottom: 44, right: 36)
        )
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .overlay(alignment: .top) { UnderClock(height: space.safeAreaInsets.top - 44) }
        .frame(height: space.size.height * share + space.safeAreaInsets.top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mapLabel)
    }

    // MARK: Words

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hike.name).font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Text(whereText).foregroundStyle(.soft)
            }
            .padding(.horizontal, 18).padding(.top, 18)
            NoticeBlock(notice: NoticeText(hike)).padding(.top, 14)
            VStack(alignment: .leading, spacing: 24) {
                if let walk = hike.walk { walkBlock(walk) }
                if hike.givesDirections { ownRoute }
                if !hike.isOutline {
                    facts
                    notes
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var away: Double? { model.whereabouts.place.map(hike.distance) }

    private var whereText: String {
        guard let away else { return hike.place }
        return "\(hike.place), \(away <= HikeView.there ? "you’re here" : "\(Units.far(away)) away")"
    }

    private var mapLabel: String {
        let closed =
            hike.access.status == .closed
            ? "All of it is closed. "
            : hike.lines(.closed).isEmpty
                ? "" : "A part of it is closed\(hike.lines(.reroute).isEmpty ? "" : ", with a signed way around it"). "
        return "\(closed)Map of \(hike.name)"
    }

    private var ownRoute: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your own route").font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            Text(
                "Tap where you want to go, and see how far it is and how long it takes. On the hike you see how far you still have to go."
            )
            .foregroundStyle(.ink)
            Button("Build a route") { draft = RouteDraft(hike: hike) }.buttonStyle(.outline)
        }
    }

    private func walkBlock(_ walk: Hike.Walk) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The walk").font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            Figures {
                Figure(
                    value: Units.duration(hours: walk.hours),
                    name: walk.climbFeet == nil ? "on level ground" : "at an easy pace")
                Figure(
                    value: Units.long(miles: walk.miles),
                    name: walk.kind == .around ? "around the outside" : walk.kindText)
                if let climb = walk.climbFeet {
                    Figure(
                        value: climb < 30 ? "Flat" : Units.height(feet: climb),
                        name: climb < 30 ? "hardly any climb" : "to climb")
                }
            }
            if walk.kind == .around {
                Text("The map shows all trails here alike, so follow the signs.")
                    .foregroundStyle(.soft)
            }
            if let apart = hike.endsApart {
                Text("The two ends are about \(Units.short(apart)) apart, which the length leaves out.")
                    .foregroundStyle(.soft)
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Good to know").font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            fact("Path", hike.surfaceText)
            if hike.shape == .oneWay, hike.walk == nil {
                fact("Length", hike.totalText)
            } else if hike.trailMiles > (hike.walk?.miles ?? 0) * 1.3 {
                fact("All trails here", Units.long(miles: hike.trailMiles))
            }
            if hike.walk?.climbFeet == nil {
                fact("Climb", hike.climbFeet.map { "About \(Units.height(feet: $0))" } ?? "Not known")
            }
            fact(
                "Parking",
                hike.parking.isEmpty
                    ? "None on our map" : hike.parking.lazy.compactMap(\.name).first ?? "Yes, on the map")
            ForEach(hike.seasons, id: \.self) { fact("Season", "\(Units.day($0.from)) to \(Units.day($0.to))") }
            fact("Dogs", hike.dogs ?? "Not known")
            fact("Map", hike.confidenceText)
            fact("Sources", hike.sources.formatted(.list(type: .and)))
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading) { factTexts(name, value) }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 16) { factTexts(name, value) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func factTexts(_ name: String, _ value: String) -> some View {
        Text(name).foregroundStyle(.soft).frame(width: textSize.isAccessibilitySize ? nil : 112, alignment: .leading)
        Text(value).fontWeight(.semibold).foregroundStyle(.ink)
    }

    @ViewBuilder private var notes: some View {
        let agency = hike.notes
        if !agency.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What the DNR says").font(.heading).accessibilityAddTraits(.isHeader)
                ForEach(agency, id: \.self) { Text($0) }
            }
            .foregroundStyle(.ink)
        }
        if !hike.issues.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What doesn’t fit").font(.heading).accessibilityAddTraits(.isHeader)
                ForEach(hike.issues, id: \.self) { Text($0) }
            }
            .foregroundStyle(.ink)
        }
    }
}
