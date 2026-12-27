import CoreLocation
import MapKit
import SwiftUI
import TrailKit
import UserNotifications

/// One hike before it starts: whether something is closed, how long it takes, and how to get there.
struct HikeView: View {
    private enum Ask: String, Identifiable {
        case far, warned, permission
        var id: Self { self }
    }

    let hike: Hike
    let pack: OfflinePack
    let findAnother: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var ask: Ask?
    /// Finds the hiker, and then starts.
    @State private var starting: Task<Void, Never>?

    /// No farther from the trail or its parking than this, m, the hiker is there.
    static let there = 400.0
    /// Farther than this, m, it is too early to start.
    static let far = 1609.344

    var body: some View {
        GeometryReader { space in
            Group {
                if textSize.isAccessibilitySize {
                    // The words need all the room, so the map scrolls away.
                    ScrollView {
                        map(space, share: 0.2).allowsHitTesting(false)
                        words
                    }
                } else {
                    VStack(spacing: 0) {
                        map(space, share: 0.37)
                        ScrollView { words }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) { dock }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.whereabouts.keepLooking() }
        // Nothing starts once the hiker has gone back.
        .onDisappear { starting?.cancel() }
        .sheet(item: $ask) { sheet($0) }
    }

    private func map(_ space: GeometryProxy, share: Double) -> some View {
        HikeMapView(
            hike: hike, pack: pack, place: model.whereabouts.place,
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
            noticeBlock(NoticeText(hike)).padding(.top, 14)
            VStack(alignment: .leading, spacing: 24) {
                if let walk = hike.walk { walkBlock(walk) }
                facts
                notes
            }
            .padding(.horizontal, 18).padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var away: Double? { model.whereabouts.place.map(hike.distance) }

    private var whereText: String {
        guard let away else { return hike.place }
        return "\(hike.place), \(away <= Self.there ? "you’re here" : "\(Units.far(away)) away")"
    }

    private var mapLabel: String {
        let closed =
            hike.access.status == .closed
            ? "All of it is closed. "
            : hike.lines(.closed).isEmpty
                ? "" : "A part of it is closed\(hike.lines(.reroute).isEmpty ? "" : ", with a signed way around it"). "
        return "\(closed)Map of \(hike.name)"
    }

    private func noticeBlock(_ notice: NoticeText) -> some View {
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

    // MARK: Buttons

    private var toWhere: String { "Directions to the \(hike.parking.isEmpty ? "start" : "parking")" }

    private var dock: some View {
        Dock {
            if hike.access.status == .closed {
                Button("Find another hike", action: findAnother).buttonStyle(.main)
            } else if let away, away <= Self.there {
                startButton.buttonStyle(.main)
            } else {
                if hike.givesDirections {
                    Button(toWhere, action: drive).buttonStyle(.main)
                } else {
                    Button("Find another hike", action: findAnother).buttonStyle(.main)
                }
                startButton.buttonStyle(.quiet)
            }
        }
    }

    private var startButton: some View {
        Button(starting == nil ? "Start hike" : "Finding you") { start() }.disabled(starting != nil)
    }

    /// Opens Apple Maps, which needs a connection. TrailGood itself never uses one.
    private func drive() {
        let parking = hike.parking(from: model.whereabouts.place)
        guard let end = parking?.coordinate ?? hike.start else { return }
        let item = MKMapItem(location: CLLocation(latitude: end.latitude, longitude: end.longitude), address: nil)
        item.name = parking?.name ?? (parking == nil ? hike.name : "Parking for \(hike.name)")
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    /// Nothing is recorded from home: too far away, the hike doesn't start.
    private var isFar: Bool { model.whereabouts.leastDistance(to: hike).map { $0 > Self.far } ?? false }

    private func start() {
        findFirst {
            if isFar { ask = .far } else if hike.isWarned { ask = .warned } else { askForPermission() }
        }
    }

    /// Looks where the hiker is, if the app may, and then goes on.
    private func findFirst(asking: Bool = false, then goOn: @escaping () -> Void) {
        guard starting == nil else { return }
        starting = Task {
            await model.whereabouts.look(for: hike, asking: asking)
            starting = nil
            if !Task.isCancelled { goOn() }
        }
    }

    /// Says why before iOS asks, the first time.
    private func askForPermission() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if CLLocationManager().authorizationStatus == .notDetermined
                || settings.authorizationStatus == .notDetermined
            {
                ask = .permission
            } else {
                begin()
            }
        }
    }

    private func begin() {
        ask = nil
        guard starting == nil else { return }
        starting = Task {
            await model.start(hike)
            starting = nil
        }
    }

    @ViewBuilder private func sheet(_ ask: Ask) -> some View {
        switch ask {
        case .far:
            AskSheet(
                title: "You’re \(away.map(Units.far) ?? "too far") away",
                texts: ["Start the hike when you get there."]
            ) {
                if hike.givesDirections {
                    Button(toWhere) {
                        self.ask = nil
                        drive()
                    }
                    .buttonStyle(.main)
                    notNow
                } else {
                    Button("Not now") { self.ask = nil }.buttonStyle(.main)
                }
            }
        case .warned:
            let notice = NoticeText(hike)
            AskSheet(
                title: notice.title, texts: [notice.text, "Posted signs come first, even off the trail on the map."]
            ) {
                Button("Start hike") {
                    // The next question comes in the same place, once this one is gone.
                    self.ask = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        askForPermission()
                    }
                }
                .buttonStyle(.main)
                notNow
            }
        case .permission:
            AskSheet(
                title: "We warn you when you leave the trail",
                texts: [
                    "And when you come near a closed part. For that, TrailGood needs your location and has to be allowed to notify you.",
                    "Your hike is saved on this iPhone and in its backups. TrailGood never sends it anywhere.",
                ]
            ) {
                Button("Allow and start") {
                    self.ask = nil
                    // Already looked for, when only the notifications are left to ask for.
                    if Whereabouts.isAllowed { return begin() }
                    findFirst(asking: true) { if isFar { self.ask = .far } else { begin() } }
                }
                .buttonStyle(.main)
                notNow
            }
        }
    }

    private var notNow: some View { Button("Not now") { ask = nil }.buttonStyle(.quiet) }
}
