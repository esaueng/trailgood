import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// The routes and hikes on this phone, each with its map.
struct MyHikesView: View {
    /// Nil when the trails could not be opened. The hikes don't need them.
    let edition: Edition?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var draft: RouteDraft?
    @State private var picksFile = false
    @State private var isShown = false

    var body: some View {
        @Bindable var model = model
        let hikes = model.recordings
        NavigationStack(path: $model.mine) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("My hikes").font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                    if let edition { routes(edition) }
                    if edition != nil { heading("Finished hikes").padding(.top, 8) }
                    if hikes.isEmpty {
                        Text("Hikes you finish show up here.").foregroundStyle(.ink)
                    } else {
                        Figures {
                            Figure(value: "\(hikes.count)", name: hikes.count == 1 ? "hike" : "hikes")
                            Figure(value: Units.long(hikes.reduce(0) { $0 + ($1.distance ?? 0) }), name: "in all")
                        }
                        card(hikes[0], height: 214, corner: 26)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(hikes.dropFirst()) { card($0, height: 146, corner: 22) }
                        }
                    }
                    if edition != nil, !hikes.isEmpty || !model.routes.isEmpty { SmallMapsCredit() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 22)
            }
            .background(.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("My hikes")
            .navigationDestination(for: AppModel.Mine.self) { MineView(mine: $0, edition: edition) }
        }
        .onAppear {
            isShown = true
            model.showNext()
        }
        .onDisappear { isShown = false }
        .onChange(of: model.next) { if isShown { model.showNext() } }
        .task { await model.hurryRoutes() }
        .buildsRoute($draft)
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.gpx, .xml]) { result in
            if case .success(let url) = result { Task { await model.open(url) } }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.figure).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
    }

    private func routes(_ edition: Edition) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Your routes")
            if !model.hasReadRoutes {
                ProgressView().padding(.top, 6)
            } else if model.routes.isEmpty {
                Text("Build a route on the trails, or open one that a friend has sent you.")
                    .foregroundStyle(.ink).padding(.top, 6)
            }
            ForEach(model.routes) { plan in
                NavigationLink(value: AppModel.Mine.route(plan.id)) { RouteRow(plan: plan, edition: edition) }
                    .buttonStyle(.plain)
                Rectangle().fill(.rule).frame(height: 1)
            }
            Flow(spacing: 8) {
                Button("Build a route") { draft = RouteDraft() }.buttonStyle(ChipButton())
                Button("Open a file") { picksFile = true }.buttonStyle(ChipButton())
            }
            .padding(.top, 14)
        }
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading),
            count: textSize.isAccessibilitySize ? 1 : 2)
    }

    private func card(_ recording: HikeRecording, height: Double, corner: Double) -> some View {
        NavigationLink(value: AppModel.Mine.hike(recording)) {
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

/// One of the hiker's hikes or routes. A view of its own, so that it follows the model: a route is opened from here in
/// the moment it is saved.
private struct MineView: View {
    let mine: AppModel.Mine
    let edition: Edition?
    @Environment(AppModel.self) private var model

    var body: some View {
        switch mine {
        case .hike(let recording):
            // It can have come into Apple Health since it was opened.
            SavedHikeView(recording: model.recordings.first { $0.id == recording.id } ?? recording, edition: edition)
        case .route(let id):
            if let edition, let plan = model.routes.first(where: { $0.id == id }) {
                RouteView(plan: plan, edition: edition)
            }
        case .opened:
            if let edition, let opened = model.opened {
                RouteView(plan: opened.plan, edition: edition, opened: opened)
            }
        }
    }
}

/// The map of where the hiker walked, the words under it, and the buttons.
private struct WalkedView<Words: View, Buttons: View>: View {
    let recording: HikeRecording
    let edition: Edition?
    @ViewBuilder let words: Words
    @ViewBuilder let buttons: Buttons
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var walked: [[Coordinate]]?
    /// All of the hike, a moment after its outline.
    @State private var full: Hike?

    var body: some View {
        GeometryReader { space in
            VStack(spacing: 0) {
                if let edition { map(edition, space) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        words
                        Figures {
                            Figure(value: Units.long(recording.distance ?? 0), name: "hiked")
                            Figure(value: Units.time(recording.time), name: "hours and minutes")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, edition == nil ? space.safeAreaInsets.top + 20 : 20)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) { Dock { buttons } }
        .task { walked = await model.lines(of: recording) }
        .task { full = try? await edition?.hike(recording.hikeID) }
    }

    private func map(_ edition: Edition, _ space: GeometryProxy) -> some View {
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

/// Right after the hike.
struct JustSavedView: View {
    let recording: HikeRecording
    let edition: Edition
    let onDone: () -> Void

    var body: some View {
        WalkedView(recording: recording, edition: edition) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved").font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Text("It’s in My hikes, on this iPhone.").foregroundStyle(.soft)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.hikeName).font(.heading).foregroundStyle(.ink)
                Text(recording.began).foregroundStyle(.soft)
            }
        } buttons: {
            Button("Done", action: onDone).buttonStyle(.main)
        }
    }
}

struct SavedHikeView: View {
    let recording: HikeRecording
    let edition: Edition?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asksToDelete = false

    var body: some View {
        WalkedView(recording: recording, edition: edition) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.hikeName).font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                Text(recording.began).foregroundStyle(.soft)
            }
        } buttons: {
            Button("Delete this hike") { asksToDelete = true }.buttonStyle(QuietButton(color: .stop))
        }
        .toolbar {
            ShareLink(
                item: GPXFile(recording: recording, store: model.store),
                preview: SharePreview("\(recording.hikeName).gpx")
            ) {
                Label("Share GPX", systemImage: "square.and.arrow.up")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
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
                        Task { if await model.deleteAlsoFromHealth(recording) { dismiss() } }
                    }
                    .buttonStyle(OutlineButton(color: .stop))
                }
                Button(canTry ? "Delete only here" : "Delete") {
                    asksToDelete = false
                    model.delete(recording)
                    dismiss()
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
