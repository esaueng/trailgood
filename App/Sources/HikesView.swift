import SwiftUI
import TrailKit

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
                let isLarge = textSize.isAccessibilitySize
                let header =
                    isLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                header {
                    title
                    if !isLarge { Spacer(minLength: 8) }
                    if edition != nil { settings }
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
        Button {
            model.frame.open(.settings, at: .tall)
        } label: {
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
        Button {
            model.frame.open(.walked(recording))
        } label: {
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

extension HikeRecording {
    fileprivate var summary: String { "\(Units.long(distance ?? 0)) in \(Units.time(time))" }
}
