import SwiftUI
import TrailKit

/// Where on the trail a photo is shown to others, on a small map. The dot moves at once, and the map stays.
struct SpotMap: View {
    let places: PhotoPlaces
    let at: Int
    let edition: Edition
    @State private var trails: [Hike]?

    var body: some View {
        let all = places.all.map(\.at)
        ZStack {
            if let trails {
                SmallMap(subject: .places(all, on: trails), edition: edition)
            } else {
                Color(uiColor: MapLook.land)
            }
            GeometryReader { space in
                if let point = SmallMaps.point(of: all[at], among: all, in: space.size) {
                    Circle().fill(.you).overlay {
                        Circle().strokeBorder(Color(uiColor: .of(MapLook.edge)), lineWidth: 3)
                    }
                    .frame(width: 24, height: 24).position(point)
                }
            }
        }
        .frame(height: 190)
        .overlay(alignment: .bottomTrailing) { MapCredit() }
        .clipShape(.rect(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of the spot, on \(places.all[at].name)")
        .accessibilityAddTraits(.isImage)
        .task(id: Set(places.all.map(\.trail))) {
            var found: [Hike] = []
            for id in Set(places.all.map(\.trail)).sorted() {
                if let hike = try? await edition.hike(id) { found.append(hike) }
            }
            if !Task.isCancelled { trails = found }
        }
    }
}
