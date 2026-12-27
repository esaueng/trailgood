import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// The hikes on this phone, each with the map of where the hiker walked.
struct MyHikesView: View {
    /// Nil when the map could not be opened. The hikes don't need it.
    let pack: OfflinePack?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let hikes = model.recordings
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("My hikes").font(.name).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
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
                        if pack != nil { SmallMapsCredit() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 22)
            }
            .background(.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("My hikes")
            .navigationDestination(for: HikeRecording.self) { SavedHikeView(recording: $0, pack: pack) }
        }
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading),
            count: textSize.isAccessibilitySize ? 1 : 2)
    }

    private func card(_ recording: HikeRecording, height: Double, corner: Double) -> some View {
        NavigationLink(value: recording) {
            VStack(alignment: .leading, spacing: 2) {
                if let pack {
                    WalkedMap(recording: recording, pack: pack)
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

/// The small map of a saved hike, once its fixes are read.
private struct WalkedMap: View {
    let recording: HikeRecording
    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @State private var walked: [[Coordinate]]?

    var body: some View {
        let hike = pack.hikes.first { $0.id == recording.hikeID }
        Group {
            if let walked {
                // Without fixes there is only the trail to show.
                SmallMap(hike: hike, pack: pack, walked: walked.isEmpty ? nil : walked, id: recording.id.uuidString)
            } else {
                Color(uiColor: MapLook.land)
            }
        }
        .task { walked = await model.lines(of: recording) }
    }
}

struct SavedHikeView: View {
    let recording: HikeRecording
    let pack: OfflinePack?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var walked: [[Coordinate]]?
    @State private var asksToDelete = false

    var body: some View {
        let began = Date(timeIntervalSince1970: recording.startedAt)
        GeometryReader { space in
            VStack(spacing: 0) {
                if let pack { map(pack, space) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recording.hikeName).font(.name).foregroundStyle(.ink)
                                .accessibilityAddTraits(.isHeader)
                            Text("\(Units.day(began)), \(began.formatted(date: .omitted, time: .shortened))")
                                .foregroundStyle(.soft)
                        }
                        Figures {
                            Figure(value: Units.long(recording.distance ?? 0), name: "hiked")
                            Figure(value: Units.time(recording.duration), name: "hours and minutes")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, pack == nil ? space.safeAreaInsets.top + 20 : 20)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Dock { Button("Delete this hike") { asksToDelete = true }.buttonStyle(QuietButton(color: .stop)) }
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
        .task { walked = await model.lines(of: recording) }
        .sheet(isPresented: $asksToDelete) {
            AskSheet(
                title: "Delete this hike?",
                texts: ["\(recording.hikeName), \(Units.long(recording.distance ?? 0)). You can’t undo this."]
            ) {
                Button("Delete") {
                    asksToDelete = false
                    model.delete(recording)
                    dismiss()
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToDelete = false }.buttonStyle(.main)
            }
        }
    }

    private func map(_ pack: OfflinePack, _ space: GeometryProxy) -> some View {
        Group {
            if let walked {
                HikeMapView(
                    hike: pack.hikes.first { $0.id == recording.hikeID }, pack: pack, walked: walked, isOver: true,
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

extension HikeRecording {
    /// From start to end, s.
    var duration: Double { (endedAt ?? startedAt) - startedAt }
    var summary: String { "\(Units.long(distance ?? 0)) in \(Units.time(duration))" }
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

extension UTType {
    fileprivate static let gpx = UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml
}
