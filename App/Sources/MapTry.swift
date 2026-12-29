import Foundation
import TrailKit

/// Which of the looks that are tried out is on, from the arguments of the app. Only for the first pictures.
enum MapTry: String {
    /// Marks for groups, only lines, and a tint.
    case marks = "A", lines = "B", tint = "C"

    static let now = UserDefaults.standard.string(forKey: "mapTry").flatMap(MapTry.init)
    static let isWithoutAround = UserDefaults.standard.bool(forKey: "mapWithoutAround")
    /// "latitude,longitude,zoom" and which way is up.
    static let pose: MapPose? = {
        let parts = (UserDefaults.standard.string(forKey: "mapAt") ?? "").split(separator: ",").compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return MapPose(
            middle: Coordinate(latitude: parts[0], longitude: parts[1]), zoom: parts[2],
            direction: parts.count > 3 ? parts[3] : 0)
    }()
}
