import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// What this year came to, how fast the hiker is, and every hike on this phone with its map. And the way to Settings.
struct HikesView: View {
    /// Nil when the trails could not be opened. The hikes don't need them.
    let edition: Edition?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.sheetRoom) private var room
    @Environment(\.isOpen) private var isOpen

    var body: some View {
        let hikes = model.recordings
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let isLarge = textSize.isAccessibilitySize
                let header = isLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                header {
                    title
                    if !isLarge { Spacer(minLength: 8) }
                    if edition != nil { settings }
                }
                .padding(.top, 2)
                if !hikes.isEmpty { thisYear.padding(.top, 14) }
                if edition != nil { pace.padding(.top, 16) }
                if hikes.isEmpty {
                    Text("No hikes yet. A hike shows up here when you finish it.").foregroundStyle(.ink)
                        .padding(.top, 18)
                } else {
                    list(hikes).padding(.top, 8)
                    if edition != nil { SmallMapsCredit().padding(.top, 14) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .accessibilityHidden(!isOpen)
        }
        .contentMargins(.bottom, room.bar + 16, for: .scrollContent)
        .onMap(MapScene())
        // Again when a hike has come or the trails are newer, as the heights are theirs.
        .task(id: Known(isOpen: isOpen, hikes: hikes.count, edition: edition?.number)) {
            if isOpen { await model.countClimbs() }
        }
    }

    private struct Known: Equatable {
        var isOpen: Bool
        var hikes: Int
        var edition: Int?
    }

    private var title: some View {
        Text("Hikes").font(.pageName).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
    }

    private var settings: some View {
        Button { model.frame.open(.settings, at: .tall) } label: {
            HStack(spacing: 7) {
                Image(systemName: "gearshape").accessibilityHidden(true)
                Text("Settings")
            }
            .font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout)).foregroundStyle(.lake)
            .padding(.leading, 12).padding(.trailing, 16).frame(minHeight: 44)
            .background(.mist, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(WordsButton())
    }

    /// The climb is only there when it is known for every hike.
    private var thisYear: some View {
        let now = Calendar.current.component(.year, from: .now)
        let year = model.years.first { $0.year == now }
        return Figures {
            Figure(value: "\(year?.hikes ?? 0)", name: year?.hikes == 1 ? "hike this year" : "hikes this year")
            if let year {
                Figure(value: Units.far(year.distance), name: "walked")
                if let climb = year.climb { Figure(value: Units.height(climb), name: "up") }
            }
        }
    }

    private var pace: some View {
        let pace = model.paces.pace
        return Button { model.frame.open(.pace, at: .tall) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your pace: \(Units.speed(pace.level))").font(.heading).foregroundStyle(.ink)
                    Text(pace.source).font(.callout).foregroundStyle(.soft)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").fontWeight(.bold).foregroundStyle(.lake).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(.mist, in: .rect(cornerRadius: 20))
        }
        .buttonStyle(WordsButton())
        .accessibilityLabel(Units.spoken("Your pace: \(Units.speed(pace.level)). \(pace.source)"))
    }

    /// The newest first. Each year before this one has a line with what it came to.
    private func list(_ hikes: [HikeRecording]) -> some View {
        let calendar = Calendar.current
        let now = calendar.component(.year, from: .now)
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(model.years) { year in
                if year.year != now {
                    Text(year.summary).font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                        .padding(.top, 22).padding(.bottom, 4)
                }
                ForEach(
                    hikes.filter {
                        calendar.component(.year, from: Date(timeIntervalSince1970: $0.startedAt)) == year.year
                    }
                ) { recording in
                    row(recording)
                    Rectangle().fill(.rule).frame(height: 1)
                }
            }
        }
    }

    private func row(_ recording: HikeRecording) -> some View {
        Button { model.frame.open(.walked(recording)) } label: {
            HStack(spacing: 14) {
                if let edition {
                    SmallMap(
                        subject: .walked(recording.id, on: edition.outline(recording.hikeID)) {
                            await model.lines(of: recording)
                        }, edition: edition
                    )
                    .frame(width: SmallMaps.row.width, height: SmallMaps.row.height).clipShape(.rect(cornerRadius: 16))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(recording.hikeName).font(.heading).foregroundStyle(.ink)
                    Text("\(Units.long(recording.distance ?? 0)) in \(Units.span(recording.time))")
                        .fontWeight(.semibold).foregroundStyle(.ink)
                    Text(Units.day(Date(timeIntervalSince1970: recording.startedAt))).foregroundStyle(.soft)
                }
                .font(.callout).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(WordsButton())
    }
}

extension HikeYear {
    /// "2025: 14 hikes, 52 mi, 6,200 ft up".
    var summary: String {
        let all = [hikes == 1 ? "1 hike" : "\(hikes) hikes", Units.far(distance), climb.map { "\(Units.height($0)) up" }]
        return "\(year): \(all.compactMap(\.self).joined(separator: ", "))"
    }
}

/// The numbers of a hike that is over.
private struct WalkedFigures: View {
    let recording: HikeRecording

    var body: some View {
        Figures {
            Figure(value: Units.long(recording.distance ?? 0), name: "hiked")
            Figure(value: Units.time(recording.time), name: "hours and minutes")
        }
    }
}

/// Right after the hike, still on the screen of the hike.
struct JustSavedView: View {
    let recording: HikeRecording
    let edition: Edition
    let onDone: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var walked: [[Coordinate]]?
    /// All of the hike, a moment after its outline.
    @State private var full: Hike?

    var body: some View {
        GeometryReader { space in
            VStack(spacing: 0) {
                map(space)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Saved").font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                            Text("It’s in Hikes, on this iPhone.").foregroundStyle(.soft)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recording.hikeName).font(.heading).foregroundStyle(.ink)
                            Text(recording.began).foregroundStyle(.soft)
                        }
                        WalkedFigures(recording: recording)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, 20)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) { Dock { Button("Done", action: onDone).buttonStyle(.main) } }
        .task { walked = await model.lines(of: recording) }
        .task { full = try? await edition.hike(recording.hikeID) }
    }

    private func map(_ space: GeometryProxy) -> some View {
        let hike = full ?? edition.outline(recording.hikeID)
        return Group {
            if let walked = walked ?? model.knownLines(of: recording) {
                HikeMapView(
                    hike: hike, ground: model.maps.ground(for: [hike?.region].compactMap(\.self), in: edition),
                    walked: walked, isOver: true,
                    insets: UIEdgeInsets(top: space.safeAreaInsets.top - 20, left: 36, bottom: 52, right: 36))
            } else {
                Color(uiColor: MapLook.land)
            }
        }
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .overlay(alignment: .top) { UnderClock(height: space.safeAreaInsets.top - 44) }
        .frame(height: space.size.height * (textSize.isAccessibilitySize ? 0.3 : 0.5) + space.safeAreaInsets.top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of where you walked")
    }
}

/// A saved hike on the sheet, and where the hiker walked on the map.
struct SavedHikeView: View {
    let recording: HikeRecording
    let edition: Edition?
    @Environment(AppModel.self) private var model
    @State private var asksToDelete = false
    @State private var walked: [[Coordinate]]?
    /// All of the hike, a moment after its outline.
    @State private var full: Hike?

    var body: some View {
        let hike = full ?? edition?.outline(recording.hikeID)
        let walked = walked ?? model.knownLines(of: recording) ?? []
        SheetPage {
            PageTitle(title: recording.hikeName, text: recording.began) {
                ShareLink(
                    item: GPXFile(recording: recording, store: model.store),
                    preview: SharePreview("\(recording.hikeName).gpx")
                ) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .semibold))
                }
                .buttonStyle(CircleButton(hasGround: false)).accessibilityLabel("Share GPX")
            }
            WalkedFigures(recording: recording).padding(.vertical, 14)
        } content: {
            EmptyView()
        } buttons: {
            Button("Delete this hike") { asksToDelete = true }.buttonStyle(QuietButton(color: .stop))
        }
        .onMap(
            MapScene(
                trails: .init(without: Set([hike?.id].compactMap(\.self))),
                walk: MapScene.Walk(hike: hike, walked: walked, isOver: true), label: "Map of where you walked"),
            MapArea(around: walked.joined()).map(MapCamera.around) ?? .free
        )
        .task { self.walked = await model.lines(of: recording) }
        .task { full = try? await edition?.hike(recording.hikeID) }
        .sheet(isPresented: $asksToDelete) {
            let isOfWatch = recording.isWorkoutOfWatch == true
            // What the watch saved may be out of reach here, and is for sure while TrailGood may not add anything.
            let canTry = recording.healthWorkout != nil && (!isOfWatch || model.health.access == .allowed)
            AskSheet(
                title: "Delete this hike?",
                texts: ["\(recording.hikeName), \(Units.long(recording.distance ?? 0)). You can’t undo this."]
                    + (recording.healthWorkout == nil
                        ? []
                        : [
                            !isOfWatch
                                ? "It was also saved to Apple Health. Remove it there too?"
                                : canTry
                                    ? "Your Apple Watch also saved it to Apple Health. Remove it there too? If that doesn’t work from your iPhone, TrailGood tells you."
                                    : "Your Apple Watch also saved it to Apple Health, where it stays. You can delete it in the Health app."
                        ])
            ) {
                if canTry {
                    Button("Delete here and in Apple Health") {
                        asksToDelete = false
                        Task { if await model.deleteAlsoFromHealth(recording) { model.frame.close() } }
                    }
                    .buttonStyle(OutlineButton(color: .stop))
                }
                Button(canTry ? "Delete only here" : "Delete") {
                    asksToDelete = false
                    model.delete(recording)
                    model.frame.close()
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToDelete = false }.buttonStyle(.main)
            }
        }
    }
}

extension HikeRecording {
    /// From start to end without the breaks, s.
    fileprivate var time: Double { duration(at: startedAt) }

    /// Such as "December 26, 9:41 AM".
    fileprivate var began: String {
        let date = Date(timeIntervalSince1970: startedAt)
        return "\(Units.day(date)), \(date.formatted(date: .omitted, time: .shortened))"
    }
}

/// The hike as a GPX file, made when it is shared.
private struct GPXFile: Transferable {
    let recording: HikeRecording
    let store: HikeStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { file in
            let xml = HikeGPX.string(name: file.recording.hikeName, fixes: try file.store.track(of: file.recording))
            let name = file.recording.hikeName.replacing("/", with: "-")
            let url = URL.temporaryDirectory.appending(path: "\(name).gpx")
            try xml.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
