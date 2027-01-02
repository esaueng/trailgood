import Foundation

/// One sign on the map for photos of other hikers that are close together.
public struct PhotoMark: Sendable, Equatable {
    /// In the order along the trail. The sign is where the first one is.
    public var photos: [ListedPhoto.ID]
    public var place: Coordinate

    /// - Parameters:
    ///   - photos: In the order along the trail.
    ///   - distance: How far apart two signs are at least, m.
    public static func all(_ photos: [PlacedPhoto], apart distance: Double) -> [PhotoMark] {
        var marks: [PhotoMark] = []
        for placed in photos {
            let place = placed.photo.place
            if let index = marks.firstIndex(where: { $0.place.isNear(place, within: distance) }) {
                marks[index].photos.append(placed.id)
            } else {
                marks.append(PhotoMark(photos: [placed.id], place: place))
            }
        }
        return marks
    }
}
