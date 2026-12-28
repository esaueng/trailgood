import SwiftUI
import TrailKit

/// Over the bar, for someone who stands where a trail starts: one tap begins the hike. It is only there with an exact
/// place, when nothing there is closed, and with the map on this iPhone.
struct Trailhead: View {
    static let height = 60.0
    /// 330 ft.
    private static let reach = 100.0

    let edition: Edition
    /// From the bottom of the screen.
    let bottom: Double
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var here: [Hike] = []

    private var isShown: Bool { !here.isEmpty && model.frame.sheet.stop == .low && !model.frame.isPutAway }

    var body: some View {
        ZStack {
            if isShown { row.transition(reduceMotion ? .opacity : .offset(y: 74).combined(with: .opacity)) }
        }
        .padding(.horizontal, Bar.edge).padding(.bottom, bottom)
        .animation(.smooth(duration: 0.36), value: isShown)
        .onChange(of: !here.isEmpty, initial: true) { model.frame.hasTrailhead = !here.isEmpty }
        .onDisappear { model.frame.hasTrailhead = false }
        .task(id: Wish(place: model.whereabouts.exactPlace, edition: edition.number, maps: Set(model.maps.files.keys))) {
            let new = await starts()
            if !Task.isCancelled { here = new }
        }
    }

    private struct Wish: Equatable {
        var place: Coordinate?
        var edition: Int
        var maps: Set<Region.ID>
    }

    private func starts() async -> [Hike] {
        guard let place = model.whereabouts.exactPlace else { return [] }
        let near = model.nearby.hikes.map(\.hike).filter {
            $0.mark?.distance(to: place) ?? .infinity < 40_000 && $0.distance(from: place) < 1000
        }
        var starts: [Hike] = []
        for outline in near {
            // Only all of it knows its parking.
            guard let hike = try? await edition.hike(outline.id), hike.begins(near: place, within: Self.reach) else {
                continue
            }
            starts.append(hike)
        }
        // Someone who has to look at a closure first finds it in the list.
        guard !starts.contains(where: { $0.isWarned || $0.isShut }), model.maps.missing(starts.compactMap(\.region)).isEmpty
        else { return [] }
        return starts
    }

    private var row: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(here.count == 1 ? here[0].name : "\(here.count) trails start here")
                    .font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).foregroundStyle(.ink)
                Text("You’re at the start").font(.subheadline).foregroundStyle(.ink)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: go) {
                Text(starts ? "Start" : "Look").font(.custom("NationalPark-ExtraBold", size: 18, relativeTo: .headline))
                    .foregroundStyle(Color(uiColor: .onGo))
                    .padding(.horizontal, 18).frame(minWidth: 84).frame(height: 46)
                    .background(.go, in: .capsule)
            }
            .buttonStyle(WordsButton())
            .accessibilityLabel(here.count == 1 ? "\(starts ? "Start" : "Look at") \(here[0].name)" : "Look at the list")
        }
        .padding(.leading, 20).padding(.trailing, 7)
        .frame(height: Self.height)
        .background {
            Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(Color.paper.opacity(0.72)) }
                .overlay { Capsule().strokeBorder(.ink.opacity(0.16), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.2), radius: 9, y: 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trailhead")
    }

    /// Nothing about its closures has to be read first.
    private var starts: Bool {
        here.count == 1 && here[0].notice(on: .now) == .noClosureListed && !here[0].access.age(at: .now).isOld
            && here[0].mayBePrivate == nil
    }

    private func go() {
        guard here.count == 1, let hike = here.first else {
            if let place = model.whereabouts.exactPlace, let area = MapArea(around: here.flatMap { $0.lines.joined() } + [place]) {
                model.frame.map.go(to: area)
            }
            return model.frame.sheet.settle(at: model.frame.sheet.opening)
        }
        if starts { model.frame.startsAtOnce = hike.id }
        model.frame.open(.hike(hike.id))
    }
}
