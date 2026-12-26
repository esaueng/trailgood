import SwiftUI
import TrailKit
import UniformTypeIdentifiers

struct SavedHikesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(model.recordings) { SavedHikeRow(recording: $0, store: model.store) }
                .onDelete { offsets in offsets.map { model.recordings[$0] }.forEach(model.delete) }
        }
        .overlay {
            if model.recordings.isEmpty {
                ContentUnavailableView(
                    "No hikes yet", systemImage: "figure.hiking", description: Text("Hikes you finish are saved here."))
            }
        }
        .navigationTitle("My hikes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SavedHikeRow: View {
    let recording: HikeRecording
    let store: HikeStore

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(recording.hikeName).font(.headline)
                Text(
                    Date(timeIntervalSince1970: recording.startedAt),
                    format: .dateTime.day().month().year().hour().minute()
                )
                .font(.subheadline).foregroundStyle(.secondary)
                Text(
                    "\(Units.long(recording.distance ?? 0)) in \(Units.time((recording.endedAt ?? recording.startedAt) - recording.startedAt))"
                )
                .font(.subheadline).monospacedDigit()
            }
            Spacer()
            ShareLink(
                item: GPXFile(recording: recording, store: store),
                preview: SharePreview("\(recording.hikeName).gpx")
            ) {
                Label("Share GPX", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// The hike as a GPX file, made when it is shared.
private struct GPXFile: Transferable {
    let recording: HikeRecording
    let store: HikeStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { file in
            let xml = HikeGPX.string(name: file.recording.hikeName, fixes: try file.store.fixes(of: file.recording))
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
