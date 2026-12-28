import SwiftUI
import TrailKit

// Where the weather goes. Whoever builds it fills these two views and needs to touch nothing else on the screens.

/// One line on Find, between how many trails there are and the list: "41°, rain from about 3 PM", for the middle of the map.
struct WeatherLine: View {
    /// What can be seen of the map.
    let sight: MapSight?

    var body: some View { EmptyView() }
}

/// On a trail's page, between elevation and daylight: official alerts, the time the hike would take from now, the hours.
struct TrailWeather: View {
    let hike: Hike
    /// How long the walk takes this hiker, s. Nil when nobody knows.
    let time: Double?

    var body: some View { EmptyView() }
}
