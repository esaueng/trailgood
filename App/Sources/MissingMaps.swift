import SwiftUI
import TrailKit

/// Between the map of a hike and its name, while the map of a region isn't on this iPhone: gets it in one tap.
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
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(.mist)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("missing-map")
        }
    }
}

/// How far the map of a region has got, and what can be done now. The same next to a trail and in Settings.
struct MapControls: View {
    let map: RegionMap
    @Environment(AppModel.self) private var model

    var body: some View {
        let maps = model.maps
        switch maps.state(of: map) {
        case .none:
            Button("Get the map, \(Units.size(map.region.mapBytes))") { maps.get(map) }.buttonStyle(.outline)
        case .running(let bytes):
            progress(bytes, "Getting the map")
            Flow(spacing: 8) {
                Button("Pause") { maps.pause(map) }
                cancel
            }
            .buttonStyle(ChipButton())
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
            Text("The new map is here. It’s used once your hike has ended.")
        case .here, .hasNewer:
            EmptyView()
        }
    }

    private var cancel: some View { Button("Cancel") { model.maps.cancel(map) } }

    private func progress(_ bytes: Int, _ what: String) -> some View {
        let all = map.region.mapBytes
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

/// The maps of all regions: which are on this iPhone, how large they are, and what to do with them.
struct MapsView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @State private var asksToDelete: RegionMap?
    /// Those that were on this iPhone, or on their way, when the page opened: they come first. It stays so while the page
    /// is open, so that nothing jumps away under the finger.
    @State private var first: Set<Region.ID>?

    var body: some View {
        let maps = model.maps
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Maps").font(.name).accessibilityAddTraits(.isHeader)
                Text(summary).font(.heading).padding(.top, 10).accessibilityIdentifier("map-space")
                Text(
                    "The trails and closures of all Michigan are always on this iPhone. A map adds the paths, roads, water, woods and hills around them, and works with no signal."
                )
                .padding(.top, 6).padding(.bottom, 8)
                ForEach(sorted(maps.regions)) { map in
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(map.region.name).font(.heading)
                            Text(counties(map.region)).foregroundStyle(.soft)
                            Text(stateText(map)).fontWeight(.semibold)
                        }
                        .accessibilityElement(children: .combine)
                        MapControls(map: map)
                        if map.files != nil, map.download == nil || maps.state(of: map) == .waitsForHike {
                            Flow(spacing: 8) {
                                if maps.state(of: map) == .hasNewer {
                                    Button("Update, \(Units.size(map.region.mapBytes))") { maps.get(map) }
                                }
                                Button("Delete") { asksToDelete = map }
                            }
                            .buttonStyle(ChipButton())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("region-\(map.id)")
                    Rectangle().fill(.rule).frame(height: 1)
                }
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background(.paper)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { if first == nil { first = began(maps.regions) } }
        .sheet(item: $asksToDelete) { map in
            AskSheet(
                title: "Delete this map?",
                texts: [
                    "\(map.region.name). That frees \(Units.size(map.bytesOnPhone)). Its trails, your hikes and your routes stay, and you can get the map again."
                ]
            ) {
                Button("Delete") {
                    asksToDelete = nil
                    maps.delete(map)
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToDelete = nil }.buttonStyle(.main)
            }
        }
    }

    private func began(_ maps: [RegionMap]) -> Set<Region.ID> {
        Set(maps.filter { $0.files != nil || $0.download != nil }.map(\.id))
    }

    private func sorted(_ maps: [RegionMap]) -> [RegionMap] {
        let first = first ?? began(maps)
        return maps.filter { first.contains($0.id) } + maps.filter { !first.contains($0.id) }
    }

    private func counties(_ region: Region) -> String {
        "\(region.counties.formatted(.list(type: .and))) \(region.counties.count == 1 ? "County" : "counties")"
    }

    private var summary: String {
        let maps = model.maps
        let count = maps.files.count
        if count == 0 { return "No map on this iPhone yet" }
        return "\(count) \(count == 1 ? "map" : "maps") on this iPhone, \(Units.size(maps.bytesOnPhone))"
    }

    private func stateText(_ map: RegionMap) -> String {
        let trails = "\(map.region.hikes) trails"
        guard map.files != nil else { return "\(trails), \(Units.size(map.region.mapBytes))" }
        let isNewer = map.hasNewer ? ". There’s a newer map." : ""
        return "\(trails). On this iPhone, \(Units.size(map.bytesOnPhone))\(isNewer)"
    }
}
