import Foundation
import TrailKit

/// What somebody can report a photo for. The service knows these words.
enum PhotoReport: String, CaseIterable {
    case person, child, `private`, intimate, violence, hate, place, copyright, other

    var words: String {
        switch self {
        case .person: "Somebody can be recognized"
        case .child: "A child is in it"
        case .private: "It shows something private, like a home or a number plate"
        case .intimate: "It shows nudity or sex"
        case .violence: "It shows violence"
        case .hate: "It’s hateful"
        case .place: "It’s not from this trail"
        case .copyright: "It was used without asking whoever took it"
        case .other: "Something else"
        }
    }
}

/// What the app says about photos of other hikers. Each shows a trail as it was, so nothing here may sound as if it were so now.
enum TrailPhotoWords {
    static let title = "Photos from hikers"
    static let then = "Each shows how it was that month, and not that the trail is open now."
    static let thenOne = "It shows how it was then, and not that the trail is open now."

    /// "Dec 2026", or "December 2026".
    static func month(_ month: ListedPhoto.Month, isShort: Bool = false) -> String {
        let parts = DateComponents(year: month.year, month: month.month, day: 15, hour: 12)
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return "\(month.year)" }
        return date.formatted(.dateTime.month(isShort ? .abbreviated : .wide).year())
    }

    /// "1.2 mi from the start". Nil when nobody can say.
    static func place(_ photo: PlacedPhoto) -> String? {
        photo.fromStart.map { $0 < 30 ? "At the start" : "\(Units.short($0)) from the start" }
    }

    /// For VoiceOver. Nobody has described what is in it.
    static func spoken(_ photo: PlacedPhoto, on trail: String) -> String {
        let place = place(photo).map { $0.prefix(1).lowercased() + $0.dropFirst() }
        return Units.spoken(
            ["Photo from a hiker", "on \(trail)", place, month(photo.photo.month)].compactMap(\.self)
                .joined(separator: ", "))
    }

    /// For VoiceOver, at the end of what the map shows.
    static func onMap(_ count: Int) -> String {
        count == 0 ? "" : ", with \(count == 1 ? "1 photo" : "\(count) photos") from hikers"
    }

    /// Under the switch.
    static func about(_ bytes: Int) -> String {
        "On the pages of trails in the regions whose maps you have. They come over Wi\u{2011}Fi"
            + (bytes > 0 ? ", and take \(Units.size(bytes)) now." : ".")
    }
}
