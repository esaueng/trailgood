import SwiftUI
import TrailKit

/// What kind of map it is. One more is one more case here, with its layers in `scripts/make-style.mjs` and its picture.
enum MapKind: String, CaseIterable, Codable {
    case map, mountain

    /// Kept for the next time, and the same on every screen.
    static let choice = Setting<MapKind>("mapKind") { .map }

    var name: String {
        switch self {
        case .map: "Map"
        case .mountain: "Mountain"
        }
    }

    /// For whoever doesn't see the picture.
    var text: String {
        switch self {
        case .map: "Trails, roads, woods and water. The hills are lightly shaded."
        case .mountain: "Height lines, stronger hills, and colors by height."
        }
    }

    var picture: String {
        switch self {
        case .map: "KindMap"
        case .mountain: "KindMountain"
        }
    }

    /// What the lines say. Their heights are from a model, so it is "about".
    @MainActor static var ofLines: String {
        let (step, strong) = Units.isMetric ? ("10\u{00A0}m", "50\u{00A0}m") : ("20\u{00A0}ft", "100\u{00A0}ft")
        return "Close up there’s a line about every \(step) of height, and a strong one every \(strong)."
    }
}

/// What Mountain can show where the hiker looks, and what there is to get for it.
enum MountainNow: Equatable {
    /// So far out that hills can't be seen.
    case far
    /// The map of the region isn't here, and the hills come with it.
    case noMap(RegionMap)
    /// The map is here, but not its height lines.
    case noLines(RegionMap)
    /// The same, and there are none to get.
    case noLinesYet(Region)
    case whole

    /// About as far out as the first strong lines go.
    static let near = 10.5

    /// - Parameter pose: Where the map is, as it came to rest last.
    @MainActor init(at pose: MapPose?, _ maps: Maps) {
        self = .whole
        guard let pose, let id = RegionOutline.region(at: pose.middle),
            let map = maps.regions.first(where: { $0.id == id })
        else { return }
        if map.files == nil {
            self = .noMap(map)
        } else if map.contoursToGet != nil {
            self = .noLines(map)
        } else if map.files?.contours == nil {
            self = .noLinesYet(map.region)
        } else if pose.zoom < Self.near {
            self = .far
        }
    }
}

/// The kinds of map, each with a picture.
struct MapKindChoice: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        let layout =
            isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            ForEach(MapKind.allCases, id: \.self) { kind in
                let isOn = MapKind.choice.value == kind
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { MapKind.choice.value = kind }
                } label: {
                    face(kind, isOn, AnyLayout(VStackLayout(alignment: isLarge ? .leading : .center, spacing: 5)))
                        .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
                }
                .buttonStyle(WordsButton())
                .accessibilityLabel(kind.name)
                .accessibilityHint(kind.text)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kind of map")
    }

    private func face(_ kind: MapKind, _ isOn: Bool, _ layout: AnyLayout) -> some View {
        layout {
            Image(decorative: kind.picture).resizable().scaledToFill()
                .frame(minWidth: 84, maxWidth: textSize.isAccessibilitySize ? 130 : .infinity)
                .frame(height: 66)
                .clipShape(.rect(cornerRadius: 13))
                .padding(3.5)
                .overlay { RoundedRectangle(cornerRadius: 16.5).strokeBorder(isOn ? Color.lake : .clear, lineWidth: 2.5) }
            HStack(spacing: 5) {
                // Not only by its color.
                if isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)) }
                Text(kind.name).font(.custom("NationalPark-Bold", size: 16, relativeTo: .callout))
            }
            .foregroundStyle(isOn ? Color.lake : .ink)
        }
    }
}

/// Under the kinds, while it is Mountain: what the lines say, or in one sentence what is missing here, with the download.
struct MountainNote: View {
    let now: MountainNow
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch now {
            case .far: Text("Look closer to see the hills.")
            case .whole: Text(MapKind.ofLines)
            case .noMap(let map):
                Text("The hills come with the map of \(map.region.name).")
                MapControls(map: map)
            case .noLines(let map):
                Text("The height lines of \(map.region.name) aren’t here yet.")
                if map.download == nil {
                    GetLines(maps: [map])
                } else {
                    MapControls(map: map)
                }
            case .noLinesYet(let region):
                Text("There are no height lines for \(region.name) yet.")
            }
        }
        .font(.subheadline).foregroundStyle(.ink)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mountain-note")
    }
}

/// Only the height lines, for maps that are here without them.
struct GetLines: View {
    let maps: [RegionMap]
    @Environment(AppModel.self) private var model

    var body: some View {
        let size = Units.size(maps.reduce(0) { $0 + ($1.contoursToGet ?? 0) })
        Button("Get the height lines, \(size)") { for map in maps { model.maps.getLines(of: map) } }
            .buttonStyle(ChipButton())
            .accessibilityLabel("Get the height lines, \(Units.spoken(size))")
    }
}

/// On the map, next to its button: what kind of map it is, and on Find the way to the rain.
struct MapKindCard: View {
    let map: MapModel
    /// How much of the map it may cover, points.
    let room: CGSize
    var rain: (() -> Void)?
    @Environment(AppModel.self) private var model
    @State private var high = 0.0

    var body: some View {
        // With the largest text it can be higher than the map.
        ScrollView {
            content.onGeometryChange(for: Double.self, of: { $0.size.height }) { high = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: min(room.width, 292), height: min(high, room.height))
        .background {
            RoundedRectangle(cornerRadius: 24).fill(.paper).shadow(color: .black.opacity(0.22), radius: 12, y: 4)
        }
        .clipShape(.rect(cornerRadius: 24).inset(by: -30))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-kinds")
        .accessibilityAction(.escape) { map.isChoosing = false }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            MapKindChoice()
            if MapKind.choice.value == .mountain {
                MountainNote(now: MountainNow(at: map.now?.view, model.maps)).padding(.horizontal, 4)
            }
            if let rain {
                Rectangle().fill(.rule).frame(height: 1)
                Button {
                    map.isChoosing = false
                    rain()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cloud.rain").font(.system(size: 18, weight: .semibold)).accessibilityHidden(true)
                        Text("Rain map").font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.system(size: 14, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.lake).padding(.horizontal, 4).frame(minHeight: 44)
                }
                .buttonStyle(WordsButton())
                .padding(.vertical, -6)
            }
        }
        .padding(12)
    }
}

/// The same in Settings, with the height lines of all maps on this iPhone.
struct MapKindView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isMountain = MapKind.choice.value == .mountain
        let lacking = model.maps.regions.filter { $0.contoursToGet != nil }
        SheetPage {
            SettingsTitle(title: "Kind of map")
            MapKindChoice().padding(.top, 14)
        } content: {
            Text(isMountain ? "\(MapKind.mountain.text) \(MapKind.ofLines)" : MapKind.map.text)
                .foregroundStyle(.ink).padding(.top, 14)
            if isMountain, !lacking.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        lacking.count == 1
                            ? "The height lines of \(lacking[0].region.name) aren’t here yet."
                            : "\(lacking.count) of your maps have no height lines yet.")
                    let idle = lacking.filter { $0.download == nil }
                    if !idle.isEmpty { GetLines(maps: idle) }
                    ForEach(lacking.filter { $0.download != nil }) { map in
                        if lacking.count > 1 { Text(map.region.name).fontWeight(.semibold) }
                        MapControls(map: map)
                    }
                }
                .foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(.mist, in: .rect(cornerRadius: 20)).padding(.top, 14)
                .accessibilityElement(children: .contain)
            }
            SmallPrint(
                "The button with the layers on the map changes it too. The heights come from a model of the ground, so they are about right and not exact."
            )
        }
        .onMap(MapScene())
    }
}
