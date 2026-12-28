import SwiftUI
import TrailKit

/// Over the bar in Find, once somebody looks closer than the rough map goes: the map of the region they look at, in one
/// tap. In Mountain also its height lines, where only those are missing. In time, while there is a signal, and never as a
/// prompt. At a trailhead the row with "Start" has its place.
struct MapOffer: View {
    /// From the bottom of the screen.
    let bottom: Double
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The region in the middle of what can be seen of the map, while its map is missing, or something of it.
    private var map: RegionMap? {
        let frame = model.frame
        guard let view = frame.map.sight?.view, view.zoom > MapStyle.near, frame.sheet.stop == .low, !frame.isPutAway,
            !frame.hasTrailhead, !frame.map.isChoosing, let id = RegionOutline.region(at: view.middle)
        else { return nil }
        if let map = model.maps.missing([id]).first { return map }
        guard MapKind.choice.value == .mountain else { return nil }
        return model.maps.regions.first { $0.id == id && $0.contoursToGet != nil }
    }

    var body: some View {
        let map = map
        ZStack {
            if let map { row(map).transition(reduceMotion ? .opacity : .offset(y: 74).combined(with: .opacity)) }
        }
        .padding(.horizontal, Bar.edge).padding(.bottom, bottom)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.36), value: map == nil)
        .onChange(of: map != nil, initial: true) { model.frame.hasOffer = map != nil }
        .onDisappear { model.frame.hasOffer = false }
    }

    private func row(_ map: RegionMap) -> some View {
        let state = model.maps.state(of: map)
        // Its map is here, and only the height lines are to come.
        let lines = map.contoursToGet
        let size = Units.size(lines ?? map.bytesToGet)
        return HStack(spacing: 10) {
            Button { model.frame.open(.maps(map.id), at: model.frame.sheet.opensTall ? .tall : .low) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title(state, lines != nil)).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline))
                    Text(map.region.name).font(.subheadline)
                }
                .foregroundStyle(.ink).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(WordsButton())
            .accessibilityHint("Opens the maps of all regions")
            if map.download == nil, [.none, .here, .hasNewer].contains(state) {
                Button { if lines == nil { model.maps.get(map) } else { model.maps.getLines(of: map) } } label: {
                    Text("Get, \(size)")
                        .font(.custom("NationalPark-ExtraBold", size: 18, relativeTo: .headline)).lineLimit(1)
                        .foregroundStyle(.onLake)
                        .padding(.horizontal, 18).frame(minWidth: 84).frame(height: 46)
                        .background(.lake, in: .capsule)
                }
                .buttonStyle(WordsButton()).fixedSize()
                .accessibilityLabel(
                    "Get the \(lines == nil ? "map" : "height lines") of \(map.region.name), \(Units.spoken(size))")
            } else if let share = map.share {
                MapRing(share: share).frame(width: 30, height: 30).padding(.trailing, 12).accessibilityHidden(true)
            }
        }
        .padding(.leading, 20).padding(.trailing, 7)
        .frame(height: Trailhead.height)
        .background {
            Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(Color.paper.opacity(0.72)) }
                .overlay { Capsule().strokeBorder(.ink.opacity(0.16), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.2), radius: 9, y: 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-offer")
    }

    private func title(_ state: Maps.State, _ isOnlyLines: Bool) -> String {
        switch state {
        case .none, .here, .hasNewer: isOnlyLines ? "No height lines yet" : "Rough map only"
        case .running: isOnlyLines ? "Getting the height lines" : "Getting the map"
        case .waitsForOthers, .waitsForHike: "Waiting"
        case .waitsForWiFi: "Waiting for Wi\u{2011}Fi"
        case .waitsForConnection: "Waiting for a connection"
        case .paused: "Paused"
        case .failed: isOnlyLines ? "They didn’t come" : "The map didn’t come"
        }
    }
}

extension RegionMap {
    /// How much of it has come, 0 to 1. Nil when nothing was asked for, or nothing goes on.
    var share: Double? {
        switch download {
        case .running(let bytes), .waitsForOthers(let bytes), .paused(let bytes), .failed(_, let bytes):
            min(Double(bytes) / Double(max(bytesToGet, 1)), 1)
        case .waitsForHike: 0
        case nil: nil
        }
    }
}

/// How much of a map has come.
struct MapRing: View {
    let share: Double

    var body: some View {
        Circle().stroke(.lake.opacity(0.25), lineWidth: 4)
            .overlay {
                Circle().trim(from: 0, to: share).stroke(.lake, style: .init(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2)
    }
}
