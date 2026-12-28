import SwiftUI
import TrailKit

/// Under the notice of a hike, while the map of a region isn't on this iPhone: gets it in one tap.
struct MissingMaps: View {
    /// Those that the hike or route needs. A route over a border needs two.
    let regions: Set<Region.ID>
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.maps.missing(regions)) { map in
            VStack(alignment: .leading, spacing: 10) {
                if model.maps.state(of: map) == .none {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("The map isn’t on this iPhone yet.").font(.heading)
                        Text("One map for the whole region: \(map.region.name).")
                    }
                } else {
                    Text("Map of \(map.region.name)").font(.heading)
                }
                MapControls(map: map)
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 14)
            .background(.mist, in: .rect(cornerRadius: 14))
            .padding(.bottom, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("missing-map")
        }
    }
}

/// How far the map of a region has got, and what can be done now. The same next to a trail and on the
/// page of all maps.
struct MapControls: View {
    let map: RegionMap
    /// Getting it is what the screen is for.
    var isMain = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let maps = model.maps
        switch maps.state(of: map) {
        case .none:
            let get = Button("Get the map, \(Units.size(map.bytesToGet))") { maps.get(map) }
            if isMain { get.buttonStyle(.main) } else { get.buttonStyle(.outline) }
        case .running(let bytes):
            progress(bytes, map.getsOnlyContours ? "Getting the height lines" : "Getting the map")
            Flow(spacing: 8) {
                Button("Pause") { maps.pause(map) }
                cancel
            }
            .buttonStyle(ChipButton())
        case .waitsForOthers(let bytes):
            progress(bytes, "Waiting")
            Text("Another map comes first.")
            cancel.buttonStyle(ChipButton())
        case .waitsForWiFi(let bytes):
            // With a hyphen that never ends a line.
            progress(bytes, "Waiting for Wi\u{2011}Fi")
            Flow(spacing: 8) {
                Button("Use cellular now") { maps.get(map, onCellular: true) }
                cancel
            }
            .buttonStyle(ChipButton())
        case .waitsForConnection(let bytes):
            progress(bytes, "Waiting for a connection")
            Text("It goes on by itself, also with TrailGood closed.")
            cancel.buttonStyle(ChipButton())
        case .paused(let bytes):
            progress(bytes, "Paused")
            Flow(spacing: 8) {
                Button("Go on") { maps.get(map) }
                cancel
            }
            .buttonStyle(ChipButton())
        case .failed(let reason):
            Text(reason).fontWeight(.semibold)
            Flow(spacing: 8) {
                Button("Try again") { maps.get(map) }
                if map.download != nil { cancel }
            }
            .buttonStyle(ChipButton())
        case .waitsForHike:
            Text("It goes on by itself once your hike has ended.")
        case .here, .hasNewer:
            EmptyView()
        }
    }

    private var cancel: some View { Button("Cancel") { model.maps.cancel(map) } }

    private func progress(_ bytes: Int, _ what: String) -> some View {
        let all = map.bytesToGet
        // Never more than all of it, and "46 of 46 MB" only when it is.
        let done = min(bytes, all)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(what), \(done / 1_000_000) of \(Units.size(all))").monospacedDigit()
            ProgressView(value: Double(done), total: Double(max(all, 1))).tint(.lake)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("map-progress")
    }
}
