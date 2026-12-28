import SwiftUI
import TrailKit

/// What can be opened from the list.
private enum Step: Hashable {
    case hike(Hike.ID), regions, region(Region.ID), place(Region.ID, TrailPlace.ID), about
}

/// The trails near the hiker, and the way to all others by region. At a trailhead one tap starts a hike.
struct StartView: View {
    /// As many as someone looks through on a wrist. All that begin right here are always shown.
    private static let most = 12

    let edition: Edition
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var list: NearbyList

    init(edition: Edition, nearby: WatchModel.Order) {
        self.edition = edition
        _list = State(initialValue: NearbyList(nearby.hikes, from: nearby.place))
    }

    var body: some View {
        let whereabouts = model.whereabouts
        let near = Array(list.hikes.prefix(max(Self.most, list.hikes.prefix { $0.isThere }.count)))
        let here = near.first.flatMap { $0.isThere ? $0 : nil }
        NavigationStack {
            List {
                if let here { hereCard(here) }
                startAnywhere
                Heading(near.isEmpty ? "Trails" : here == nil ? "Trails near you" : "Other trails")
                if edition.closureAge(at: .now).isOld { OldClosures(read: edition.closuresRead) }
                if near.isEmpty { locationRow(whereabouts) }
                if model.sender.waiting > 0 {
                    Text(
                        model.sender.waiting == 1
                            ? "1 finished hike goes to your iPhone once that is near."
                            : "\(model.sender.waiting) finished hikes go to your iPhone once that is near."
                    )
                    .font(.words).foregroundStyle(.soft).listRowBackground(Color.clear)
                }
                ForEach(near.dropFirst(here == nil ? 0 : 1)) { near in
                    NavigationLink(value: Step.hike(near.id)) { HikeRow(hike: near.hike, whereText: near.whereText) }
                }
                if near.isEmpty {
                    RegionRows(edition: edition)
                } else {
                    NavigationLink(value: Step.regions) {
                        CountRow(name: "All of Michigan", count: edition.hikes.count)
                    }
                }
                NavigationLink("About the data", value: Step.about).font(.words)
            }
            .modifier(KeepsStill(list: $list, edition: edition.number))
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .hike(let id): HikeView(id: id, edition: edition)
                case .regions:
                    List {
                        Heading("All of Michigan")
                        RegionRows(edition: edition)
                    }
                case .region(let id): RegionView(region: id, edition: edition)
                case .place(let region, let id): PlaceView(region: region, place: id)
                case .about: AboutView(edition: edition)
                }
            }
        }
        .task(id: phase) { if phase == .active { await whereabouts.keepLooking() } }
        .task(id: whereabouts.place) { await model.sortTrails() }
    }

    private func hereCard(_ near: Nearby) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Without the place, so that the button is in sight.
            NavigationLink(value: Step.hike(near.id)) {
                HikeRow(hike: near.hike, whereText: near.awayText, isLarge: true)
            }
            .buttonStyle(.plain)
            if near.hike.access.status != .closed { StartButton(hike: near.hike) }
        }
        .padding(.vertical, 6)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
    }

    /// Right where the hiker is, without a trail.
    private var startAnywhere: some View {
        Button {
            model.startWithoutTrail()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.starting == Hike.ownWay ? "Finding you" : "Start a hike").font(.heading).foregroundStyle(
                    .lake)
                Text("No trail needed").font(.words).foregroundStyle(.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .disabled(model.starting != nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("start-anywhere")
    }

    @ViewBuilder private func locationRow(_ whereabouts: Whereabouts) -> some View {
        if let issue = whereabouts.issue {
            Text(issue.text).font(.words).foregroundStyle(.care).listRowBackground(Color.clear)
        } else {
            Button(whereabouts.isLooking ? "Finding you" : "Show the nearest first") {
                Task { await whereabouts.look(asking: true) }
            }
            .font(.heading).foregroundStyle(.lake)
            .disabled(whereabouts.isLooking)
        }
    }
}

/// Shows a new order of the trails only when it moves nothing under the finger (`NearbyList`).
private struct KeepsStill: ViewModifier {
    /// What decides whether there is something new to show.
    private struct Version: Equatable {
        var edition: Int
        var place: Coordinate?
    }

    @Binding var list: NearbyList
    /// The edition the list has shown first.
    @State var edition: Int
    @Environment(WatchModel.self) private var model
    @State private var isMoving = false
    @State private var isAtTop = true

    private var moment: NearbyList.Moment { isMoving ? .moving : isAtTop ? .atTop : .furtherDown }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top < 60
            } action: {
                isAtTop = $1
            }
            .onChange(of: Version(edition: model.nearby.edition, place: model.nearby.place), initial: true) {
                let new = model.nearby
                if new.edition != edition, new.place != nil || !list.hikes.isEmpty {
                    edition = new.edition
                    list.renew(new.hikes, from: new.place, at: moment)
                } else if let place = new.place {
                    list.offer(new.hikes, from: place, at: moment)
                }
            }
            .onChange(of: moment) { list.settle(at: moment) }
    }
}

/// The name of a list, in it.
private struct Heading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.now).lineHeight(.tight).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            .listRowBackground(Color.clear)
    }
}

/// For all trails at once, so that the list needn't say it on every row.
private struct OldClosures: View {
    let read: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                MarkSign(mark: "!", color: .care)
                Text("Closures are old").font(.heading).lineHeight(.tight).foregroundStyle(.care)
            }
            Text("Last read on \(Units.day(read)). Trails may have closed since. \(NoticeText.getNew)")
                .font(.words).foregroundStyle(.ink)
        }
        .padding(.vertical, 6)
        .listRowBackground(RoundedRectangle(cornerRadius: 14).fill(.careGround))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("old-closures")
    }
}

// MARK: All trails

/// A region or a place, and how many trails it has.
private struct CountRow: View {
    let name: String
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.heading).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(count == 1 ? "1 trail" : "\(count.formatted()) trails").font(.words).foregroundStyle(.soft)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct RegionRows: View {
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        ForEach(edition.regions.sorted { $0.name < $1.name }) { region in
            let places = model.places[region.id] ?? []
            // Isle Royale is one park, and needs no list for that.
            let step = places.count == 1 ? Step.place(region.id, places[0].id) : .region(region.id)
            NavigationLink(value: step) {
                CountRow(name: region.name, count: places.reduce(0) { $0 + $1.hikes.count })
            }
        }
    }
}

private struct RegionView: View {
    let region: Region.ID
    let edition: Edition
    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            Heading(edition.region(region)?.name ?? "")
            ForEach(model.places[region] ?? []) { place in
                NavigationLink(value: Step.place(region, place.id)) {
                    CountRow(name: place.name, count: place.hikes.count)
                }
            }
        }
    }
}

private struct PlaceView: View {
    let region: Region.ID
    let place: TrailPlace.ID
    @Environment(WatchModel.self) private var model

    var body: some View {
        let me = model.whereabouts.place
        List {
            Heading(place)
            ForEach(model.places[region]?.first { $0.id == place }?.hikes ?? []) { hike in
                NavigationLink(value: Step.hike(hike.id)) {
                    HikeRow(hike: hike, whereText: Nearby(hike: hike, away: me.map(hike.distance)).awayText)
                }
            }
        }
    }
}

private struct HikeRow: View {
    let hike: Hike
    /// Nil where nobody knows, and where the list says it already.
    let whereText: String?
    var isLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Never cut off: many names only differ at the end.
            Text(hike.name).font(isLarge ? .now : .heading).lineHeight(.tight).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            Text(hike.summary).foregroundStyle(.ink)
            if let whereText { Text(whereText).foregroundStyle(.soft) }
            NoticeFlag(notice: NoticeText(hike))
            if hike.mayBePrivate != nil { LandTitle(font: .words) }
        }
        .font(.words)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The word and sign for a closure, as in a list.
private struct NoticeFlag: View {
    let notice: NoticeText

    var body: some View {
        if let brief = notice.brief {
            HStack(spacing: 5) {
                NoticeSign(notice: notice)
                Text(brief).fontWeight(.bold).foregroundStyle(notice.color)
            }
        }
    }
}

/// For a trail on land that may be private, in a list and on its page.
private struct LandTitle: View {
    let font: Font

    var body: some View {
        HStack(spacing: 5) {
            MarkSign(mark: "?", color: .care)
            Text(LandText.title).font(font).fontWeight(.bold).foregroundStyle(.care)
        }
    }
}

/// "!" or "?" on a colored circle.
struct MarkSign: View {
    let mark: String
    let color: Color
    @ScaledMetric private var size = 18

    var body: some View {
        Text(mark).font(.line).foregroundStyle(.careGround)
            .frame(width: size, height: size).background(color, in: .circle)
            .accessibilityHidden(true)
    }
}

private struct NoticeSign: View {
    let notice: NoticeText
    @ScaledMetric private var size = 18

    var body: some View {
        if let mark = notice.mark {
            MarkSign(mark: mark, color: notice.color)
        } else if notice.tone == .stop {
            Sign.closed.image.frame(width: size, height: size).foregroundStyle(notice.color)
        }
    }
}

extension NoticeText {
    fileprivate var color: Color {
        switch tone {
        case .stop: .stop
        case .care: .care
        case .quiet: .ink
        }
    }

    fileprivate var ground: Color {
        switch tone {
        case .stop: .stopGround
        case .care: .careGround
        case .quiet: .mist
        }
    }
}

private struct StartButton: View {
    let hike: Hike
    var isMain = true
    @Environment(WatchModel.self) private var model

    var body: some View {
        let button = Button(model.starting == hike.id ? "Finding you" : "Start hike") { model.start(hike) }
            .disabled(model.starting != nil)
        if isMain {
            button.buttonStyle(.main).handGestureShortcut(.primaryAction)
        } else {
            button.buttonStyle(.outline)
        }
    }
}

/// One hike before it starts, with the same rules as on the phone.
private struct HikeView: View {
    let id: Hike.ID
    let edition: Edition
    /// All of it, a moment after its outline is on screen. From which edition, as a newer one can have other closures.
    @State private var full: (hike: Hike, edition: Int)?
    /// As it was last, for when a newer edition no longer has it.
    @State private var last: Hike?

    var body: some View {
        let known = full.flatMap { $0.edition == edition.number ? $0.hike : nil }
        Group {
            if let hike = known ?? edition.outline(id) ?? last { HikePage(hike: hike) }
        }
        .task(id: edition.number) {
            last = edition.outline(id) ?? last
            if let hike = try? await edition.hike(id) { full = (hike, edition.number) }
        }
    }
}

private struct HikePage: View {
    /// In outline at first. Its closures are known, but not where it begins.
    let hike: Hike
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let near = Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance))
        let notice = NoticeText(hike)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hike.name).font(.now).lineHeight(.tight).foregroundStyle(.ink).accessibilityAddTraits(
                        .isHeader)
                    Text(near.awayText ?? hike.place).foregroundStyle(.soft)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        NoticeSign(notice: notice)
                        Text(notice.title).font(.heading).lineHeight(.tight).foregroundStyle(notice.color)
                    }
                    Text(notice.text).foregroundStyle(.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(notice.ground, in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("notice")
                if let land = LandText(hike) {
                    VStack(alignment: .leading, spacing: 3) {
                        LandTitle(font: .heading)
                        Text(land.text).foregroundStyle(.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.careGround, in: .rect(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("land")
                }
                Text(hike.summary).foregroundStyle(.ink)
                buttons(near)
                DrawnMap(ground: MapGround(hike))
                    .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                    .accessibilityElement().accessibilityLabel("Map of \(hike.name)")
            }
            .font(.words)
            .padding(.horizontal, 4)
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { if model.session == nil, model.ask == nil { model.cancelStart() } }
    }

    @ViewBuilder private func buttons(_ near: Nearby) -> some View {
        if hike.access.status == .closed {
            Button("Find another trail") { dismiss() }.buttonStyle(.main)
        } else if hike.isOutline {
            // For the moment until all of it is read. As many as after it, so that nothing jumps.
            Group {
                Button(near.isThere ? "Start hike" : hike.isShut ? "Find another trail" : "Directions") {}
                    .buttonStyle(.main)
                if !near.isThere { Button("Start hike") {}.buttonStyle(.outline) }
            }
            .disabled(true)
        } else if near.isThere {
            StartButton(hike: hike)
        } else {
            if hike.givesDirections {
                Button(hike.toWhere) { hike.drive(from: model.whereabouts.place) }.buttonStyle(.main)
            } else {
                Button("Find another trail") { dismiss() }.buttonStyle(.main)
            }
            StartButton(hike: hike, isMain: false)
        }
    }
}

/// What has to be asked before a hike starts.
struct AskView: View {
    let ask: WatchModel.Ask
    @Environment(WatchModel.self) private var model

    var body: some View {
        let hike = ask.hike
        switch ask {
        case .tooFar:
            QuestionView(question: .tooFar(model.whereabouts.place.map(hike.distance))) {
                if hike.givesDirections {
                    Button(hike.toWhere) {
                        model.ask = nil
                        hike.drive(from: model.whereabouts.place)
                    }
                    .buttonStyle(.main)
                    notNow
                } else {
                    Button("Not now") { model.ask = nil }.buttonStyle(.main)
                }
            }
        case .warned:
            QuestionView(question: .warned(NoticeText(hike))) {
                Button("Start hike") {
                    model.ask = nil
                    model.start(hike, isWarned: true)
                }
                .buttonStyle(.main)
                notNow
            }
        case .permission:
            QuestionView(
                question: StartQuestion(
                    title: hike.hasNoTrail
                        ? "TrailGood needs your location" : "We tap your wrist when you leave the trail",
                    texts: [
                        hike.hasNoTrail
                            ? "It saves where you walk, leads you back the way you came, and taps your wrist near the closed parts it knows of. To go on with the screen off it needs a workout in Apple Health. Notifications take over if that workout stops."
                            :                        "And when you come near a closed part. For that, TrailGood needs your location, and a workout in Apple Health to go on with the screen off. Notifications take over if that workout stops.",
                        "Your hike is saved on this watch and your iPhone, and in their backups. TrailGood never sends it anywhere else.",
                    ])
            ) {
                Button("Allow and start") {
                    model.ask = nil
                    model.allowAndStart(hike)
                }
                .buttonStyle(.main)
                notNow
            }
        case .permissionToFollow:
            QuestionView(
                question: StartQuestion(
                    title: "This hike is on your iPhone too",
                    texts: [
                        "To tap your wrist with the screen off this watch needs a workout in Apple Health, and to go on without your iPhone it needs your location."
                    ])
            ) {
                Button("Allow") {
                    model.ask = nil
                    Task { await model.allowToFollow() }
                }
                .buttonStyle(.main)
                notNow
            }
        }
    }

    private var notNow: some View { Button("Not now") { model.ask = nil }.buttonStyle(.outline) }
}

private struct AboutView: View {
    let edition: Edition

    var body: some View {
        let read = Units.day(edition.closuresRead)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("About the data").font(.now).accessibilityAddTraits(.isHeader)
                Text(
                    "\(edition.hikes.count.formatted()) trails in all of Michigan, put together on \(Units.day(edition.published))."
                )
                Text(
                    edition.closureAge(at: .now).isOld
                        ? "Closures are old, last read on \(read). \(NoticeText.getNew)" : "Closures read on \(read)."
                )
                Text("Newer trails and closures come from TrailGood on your iPhone, by themselves.")
                Text("Trails change and close. Posted signs and official notices come first.")
                Text(edition.attribution).font(.footnote)
            }
            .font(.words).foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }
}
