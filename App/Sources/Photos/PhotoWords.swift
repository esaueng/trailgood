import Foundation
import TrailKit

/// What the app says about the hiker's own photos.
enum PhotoWords {
    static func staysHere(unlessSent canBeSent: Bool = false) -> String {
        "They stay on this iPhone\(canBeSent ? ", unless you send one to other hikers" : ""). TrailGood keeps a smaller copy, and changes nothing in Photos."
    }

    // MARK: Where

    /// Such as "1.2 mi in". Nil when nobody knows.
    static func place(_ spot: PhotoSpot?) -> String? {
        guard let spot else { return nil }
        // Within what GPS is out by.
        if spot.isOnce, spot.along < 30 { return "At the start" }
        let along = "\(Units.long(spot.along)) in"
        return spot.isOnce ? along : "\(along) or later"
    }

    /// Under a small one.
    static func short(_ spot: PhotoSpot?) -> String { place(spot) ?? "No place" }

    /// Under a large one.
    static func long(_ spot: PhotoSpot?) -> String {
        guard let spot else { return "We don’t know where on the hike it was taken." }
        let place = place(spot) ?? ""
        return spot.isOnce ? place : "\(place). You came by here more than once."
    }

    static func number(_ index: Int, of count: Int) -> String { "Photo \(index + 1) of \(count)" }

    /// The photos that belong to the hike without a place. Nil when all have one.
    static func withoutPlace(_ photos: [HikePhoto]) -> String? {
        let without = photos.count { $0.spot == nil }
        if without == 0 { return nil }
        if without == photos.count {
            return without == 1
                ? "It has no place on the map. We don’t know where on the hike it was taken."
                : "They have no place on the map. We don’t know where on the hike they were taken."
        }
        return without == 1
            ? "1 of them has no place on the map. We don’t know where on the hike it was taken."
            : "\(without) of them have no place on the map. We don’t know where on the hike they were taken."
    }

    /// For VoiceOver, at the end of what the map shows.
    static func onMap(_ photos: [HikePhoto]) -> String {
        let placed = photos.count { $0.spot != nil }
        return placed == 0 ? "" : ", with \(placed == 1 ? "1 photo" : "\(placed) photos")"
    }

    // MARK: Adding

    static func adding(_ adding: HikePhotos.Adding) -> String {
        adding.count == 1 ? "Adding the photo" : "Adding photo \(adding.number) of \(adding.count)"
    }

    /// Everything that didn't go as the hiker may think, each in a sentence or two.
    static func problems(_ outcome: HikePhotos.Outcome) -> [String] {
        func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
        var all: [String] = []
        if outcome.notLoaded > 0 {
            let they = outcome.notLoaded == 1 ? "It" : "They"
            all.append(
                "Couldn’t load \(photos(outcome.notLoaded)). \(they) may only be in iCloud. Try again with a connection."
            )
        }
        if outcome.noPicture > 0 {
            all.append("TrailGood can’t read \(photos(outcome.noPicture)).")
        }
        if outcome.notSaved > 0 {
            all.append(
                "Couldn’t save \(photos(outcome.notSaved)). "
                    + (outcome.isNoRoom ? "Free some space on your iPhone and try again." : "Try again."))
        }
        return all
    }

    /// Nothing is wrong with that. Nil when there were none.
    static func wereThere(_ outcome: HikePhotos.Outcome) -> String? {
        switch outcome.wereThere {
        case 0: nil
        case 1: "1 photo was already here."
        default: "\(outcome.wereThere) photos were already here."
        }
    }

    // MARK: Deleting

    /// For the question before hikes are deleted. Nil without photos.
    static func beforeDeleting(_ count: Int, ofAllHikes: Bool = false) -> String? {
        if count == 0 { return nil }
        let whose = ofAllHikes ? "in them" : "in it"
        return count == 1
            ? "The photo \(whose) is deleted too. Nothing changes in Photos."
            : "The \(count) photos \(whose) are deleted too. Nothing changes in Photos."
    }

    /// For "Your data".
    static func total(_ total: (count: Int, bytes: Int)) -> String {
        total.count == 0 ? "None" : "\(total.count), \(Units.size(total.bytes))"
    }
}
