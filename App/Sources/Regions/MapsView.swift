import SwiftUI
import TrailKit

/// The maps of all regions, on the map of the state and in a list: which are on this iPhone, how large they are, and what to
/// do with them.
struct MapsView: View {
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    @State private var picked: Region.ID?
    /// Else it is the region the hiker is in, once that is known.
    @State private var hasPicked: Bool
    @State private var asksToDelete: RegionMap?
    /// Those that were on this iPhone, or on their way, when the page opened: they come first. It stays so while the page
    /// is open, so that nothing jumps away under the finger.
    @State private var first: Set<Region.ID>?
    /// Asked again whenever a map has come or gone.
    @State private var free = Maps.bytesFree

    init(edition: Edition, picked: Region.ID?) {
        self.edition = edition
        _picked = State(initialValue: picked)
        _hasPicked = State(initialValue: picked != nil)
    }

    var body: some View {
        let maps = model.maps
        SheetPage {
            SettingsTitle(title: "Maps on this iPhone")
            Text(summary).foregroundStyle(.ink).padding(.top, 2).accessibilityIdentifier("map-space")
            if model.trailPhotos.bytes > 0 {
                Text("Photos from hikers take \(Units.size(model.trailPhotos.bytes)) more.").foregroundStyle(.ink)
                    .accessibilityIdentifier("photo-space")
            }
            card.padding(.top, 14)
            GroupName("All regions")
        } content: {
            // Not a lazy one, as VoiceOver has to know all of them. There are 13.
            SettingsList {
                ForEach(sorted(maps.regions)) { map in
                    RegionRow(map: map, isPicked: map.id == picked) {
                        pick(map.id)
                    } delete: {
                        asksToDelete = map
                    }
                }
            }
            all
            GroupName("By themselves")
            SettingsList {
                SwitchLine(
                    "Only on Wi\u{2011}Fi", "Otherwise a map can use your cellular data.",
                    isOn: Binding { Maps.onlyOnWiFi.value } set: { maps.set(onlyOnWiFi: $0) })
                SwitchLine(
                    "Keep them up to date", "Newer maps come when you open TrailGood, never during a hike.",
                    isOn: Binding {
                        Maps.keepsNew.value
                    } set: {
                        Maps.keepsNew.value = $0
                        if $0, model.session == nil { Task { await maps.renew() } }
                    })
            }
            SmallPrint(
                "A map works with no signal and stays until you delete it. The trails and closures of all Michigan are always on this iPhone, without any map."
            )
        }
        .onMap(scene, MapArea(around: RegionOutline.all.flatMap { $0.areas.joined() }).map(MapCamera.around) ?? .free)
        .onAppear { if first == nil { first = began(maps.regions) } }
        .onChange(of: model.whereabouts.place, initial: true) {
            if !hasPicked { picked = model.whereabouts.place.flatMap { RegionOutline.region(at: $0) } }
        }
        .onChange(of: isOpen, initial: true) {
            model.frame.map.onPick = isOpen ? { tapped($0) } : nil
        }
        .onDisappear { model.frame.map.onPick = nil }
        .onChange(of: Set(maps.files.keys)) { free = Maps.bytesFree }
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

    // MARK: On the map

    private var scene: MapScene {
        let looks = model.maps.regions.map { map in
            let state = model.maps.state(of: map)
            let isDone = map.files != nil && map.download == nil
            // Whole percents, as the map is drawn again for each change.
            let percent = map.share.map { Int($0 * 100) }
            let text =
                isDone
                ? "" : state == .none ? Units.size(map.bytesToGet) : percent.map { "\($0)%" } ?? ""
            return (
                map.id,
                RegionLooks.Look(isHere: map.files != nil, share: percent.map { Double($0) / 100 }, text: text)
            )
        }
        return MapScene(
            trails: nil, regions: RegionLooks(looks: Dictionary(uniqueKeysWithValues: looks), picked: picked),
            label: "Map of the regions. They are all in the list below.")
    }

    private func tapped(_ place: Coordinate) {
        // Isle Royale is small, and a finger is not. Beside the state it means nothing.
        if let region = RegionOutline.region(at: place, within: 25_000) { pick(region) }
    }

    private func pick(_ region: Region.ID) {
        (picked, hasPicked) = (region, true)
        model.frame.wantsTop += 1
        // The card is in the part of the page that is always in sight.
        if model.frame.sheet.stop > .low, !model.frame.sheet.opensTall { model.frame.sheet.settle(at: .low) }
    }

    // MARK: The one that is picked

    @ViewBuilder private var card: some View {
        if let map = model.maps.regions.first(where: { $0.id == picked }) {
            let state = model.maps.state(of: map)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(map.region.name).font(.heading)
                    Text(about(map)).foregroundStyle(.soft)
                }
                .accessibilityElement(children: .combine)
                MapControls(map: map, isMain: true)
                if map.files != nil, map.download == nil || state == .waitsForHike {
                    Flow(spacing: 8) {
                        if state == .hasNewer {
                            let size = Units.size(map.bytesToGet)
                            Button(map.lacksOnlyLines ? "Get the height lines, \(size)" : "Update, \(size)") {
                                model.maps.get(map)
                            }
                        }
                        Button("Delete") { asksToDelete = map }
                    }
                    .buttonStyle(ChipButton())
                }
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.mist, in: .rect(cornerRadius: 20))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("picked-region")
        } else {
            Text("Tap a region to get its map.").foregroundStyle(.soft)
        }
    }

    private func about(_ map: RegionMap) -> String {
        let place = model.whereabouts.place
        let isHere = place.flatMap { RegionOutline.region(at: $0) } == map.id
        let size = map.files == nil ? nil : "On this iPhone, \(Units.size(map.bytesOnPhone))."
        return [
            isHere ? "You’re here." : nil, "\(map.region.hikes) trails.", size,
            map.lacksOnlyLines ? "Its height lines aren’t here yet." : map.hasNewer ? "There’s a newer map." : nil,
        ].compactMap(\.self).joined(separator: " ")
    }

    // MARK: All of them

    private func began(_ maps: [RegionMap]) -> Set<Region.ID> {
        Set(maps.filter { $0.files != nil || $0.download != nil }.map(\.id))
    }

    private func sorted(_ maps: [RegionMap]) -> [RegionMap] {
        let first = first ?? began(maps)
        return maps.filter { first.contains($0.id) } + maps.filter { !first.contains($0.id) }
    }

    /// "2 of 13 regions, 118 MB. 41 GB are free."
    private var summary: String {
        let maps = model.maps
        let count = maps.files.count
        let here =
            count == 0
            ? "No map on this iPhone yet."
            : "\(count) of \(maps.regions.count) regions, \(Units.size(maps.bytesOnPhone))."
        return [here, free.map { "\(Units.size($0)) are free." }].compactMap(\.self).joined(separator: " ")
    }

    @ViewBuilder private var all: some View {
        let missing = model.maps.regions.filter { $0.files == nil && $0.download == nil }
        let bytes = missing.reduce(0) { $0 + $1.bytesToGet }
        if missing.count > 1 {
            Button("Get all of Michigan, \(Units.size(bytes))\(missing.count < model.maps.regions.count ? " more" : "")") {
                model.maps.getAll()
            }
            .buttonStyle(.outline).padding(.top, 14)
            if let free, free < bytes { SmallPrint("There isn’t enough room on this iPhone for all of them.") }
        }
    }
}

/// A region in the list: a tap on its name shows it on the map, and the button at its end does what is next.
private struct RegionRow: View {
    let map: RegionMap
    let isPicked: Bool
    let pick: () -> Void
    let delete: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let state = model.maps.state(of: map)
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button(action: pick) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(map.region.name).fontWeight(.semibold).foregroundStyle(.ink)
                    Text(text(state)).font(.subheadline).foregroundStyle(.soft).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(WordsButton())
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            .accessibilityHint("Shows it on the map")
            action(state)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("region-\(map.id)")
    }

    @ViewBuilder private func action(_ state: Maps.State) -> some View {
        let maps = model.maps
        switch state {
        case .none: words("Get") { maps.get(map) }
        case .here: words("Delete", .stop, delete)
        case .hasNewer: words("Update") { maps.get(map) }
        case .paused: words("Go on") { maps.get(map) }
        case .failed: words("Try again") { maps.get(map) }
        case .running, .waitsForOthers, .waitsForWiFi, .waitsForConnection, .waitsForHike:
            Button { maps.cancel(map) } label: {
                MapRing(share: map.share ?? 0).frame(width: 34, height: 34)
                    .overlay { RoundedRectangle(cornerRadius: 2.5).fill(.lake).frame(width: 11, height: 11) }
                    .frame(width: 60, height: 44)
            }
            .buttonStyle(WordsButton()).accessibilityLabel("Cancel, \(map.region.name)")
        }
    }

    private func words(_ name: String, _ color: Color = .lake, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(name).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).foregroundStyle(color)
                .padding(.horizontal, textSize.isAccessibilitySize ? 0 : 8).frame(minHeight: 44)
        }
        .buttonStyle(WordsButton())
        .accessibilityLabel("\(name), \(map.region.name)")
    }

    private func text(_ state: Maps.State) -> String {
        let all = map.bytesToGet
        func share(_ bytes: Int) -> String { "\(min(bytes, all) / 1_000_000) of \(Units.size(all))" }
        return switch state {
        case .none: "\(map.region.hikes) trails, \(Units.size(all))"
        case .here: "On this iPhone, \(Units.size(map.bytesOnPhone))"
        case .hasNewer:
            map.lacksOnlyLines ? "On this iPhone, without its height lines" : "On this iPhone. There’s a newer map."
        case .running(let bytes): share(bytes)
        case .waitsForOthers: "Waiting"
        case .waitsForWiFi: "Waiting for Wi\u{2011}Fi"
        case .waitsForConnection: "Waiting for a connection"
        case .waitsForHike: "Waiting until your hike has ended"
        case .paused(let bytes): "Paused, \(share(bytes))"
        case .failed(let reason): reason
        }
    }
}

extension RegionMap {
    /// There is nothing newer of its map but the height lines, which it was made without.
    fileprivate var lacksOnlyLines: Bool { hasNewer && contoursToGet == bytesToGet }
}
