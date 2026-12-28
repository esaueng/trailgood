import SwiftUI
import TrailKit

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
                if edition != nil { StartAnywhere().padding(.top, 12) }
                if !hikes.isEmpty { thisYear.padding(.top, 16) }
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
        return Button {
            model.frame.open(.pace, at: .tall)
        } label: {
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
        Button {
            model.frame.open(.walked(recording))
        } label: {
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
