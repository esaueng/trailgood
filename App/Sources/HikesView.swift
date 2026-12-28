import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// The hikes on this phone, each with its map, and the way to Settings.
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
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        title
                        Spacer(minLength: 8)
                        if edition != nil { settings }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        title
                        if edition != nil { settings }
                    }
                }
                .padding(.top, 2)
                if hikes.isEmpty {
                    Text("No hikes yet. A hike shows up here when you finish it.").foregroundStyle(.ink)
                } else {
                    Figures {
                        Figure(value: "\(hikes.count)", name: hikes.count == 1 ? "hike" : "hikes")
                        Figure(value: Units.long(hikes.reduce(0) { $0 + ($1.distance ?? 0) }), name: "in all")
                    }
                    card(hikes[0], height: 214, corner: 26)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(hikes.dropFirst()) { card($0, height: 146, corner: 22) }
                    }
                    if edition != nil { SmallMapsCredit() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .accessibilityHidden(!isOpen)
        }
        .contentMargins(.bottom, room.bar + 16, for: .scrollContent)
        .onMap(MapScene())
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

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading),
            count: textSize.isAccessibilitySize ? 1 : 2)
    }

    private func card(_ recording: HikeRecording, height: Double, corner: Double) -> some View {
        Button { model.frame.open(.walked(recording)) } label: {
            VStack(alignment: .leading, spacing: 2) {
                if let edition {
                    SmallMap(
                        subject: .walked(recording.id, on: edition.outline(recording.hikeID)) {
                            await model.lines(of: recording)
                        }, edition: edition
                    )
                    .frame(height: height).clipShape(.rect(cornerRadius: corner)).padding(.bottom, 7)
                }
                Text(recording.hikeName).font(.heading).foregroundStyle(.ink)
                Text(recording.summary).fontWeight(.semibold).foregroundStyle(.ink)
                Text(Units.day(Date(timeIntervalSince1970: recording.startedAt))).foregroundStyle(.soft)
            }
            .font(.callout).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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
    fileprivate var summary: String { "\(Units.long(distance ?? 0)) in \(Units.time(time))" }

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
