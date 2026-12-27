import Foundation
import TrailKit

extension Route.Shape {
    var text: String {
        switch self {
        case .loop: "loop"
        case .thereAndBack: "there and back"
        case .oneWay: "one way"
        }
    }
}

extension Route {
    /// One line on how long it is, as for a hike.
    var summary: String {
        let length = "\(Units.long(length)) \(shape.text)"
        return hours.map { "About \(Units.duration(hours: $0)), \(length)" } ?? length
    }
}

/// Why a place can't be added to a route.
struct RefusalText {
    let title: String
    let text: String
    let isClosed: Bool

    init(_ refusal: RouteBuilder.Refusal) {
        switch refusal {
        case .notATrail: (title, text, isClosed) = ("No trail there", "Tap closer to a trail.", false)
        case .closed(let reasons):
            (title, isClosed) = ("This part is closed", true)
            text = (reasons.map(NoticeText.sentence) + ["Choose another trail."]).joined(separator: " ")
        case .unplaced(let hike):
            (title, isClosed) = ("No route here", true)
            text = "A part of \(hike) is closed or rerouted, and we can’t show where on the map."
        case .here: (title, text, isClosed) = ("You’re there already", "Tap further along a trail.", false)
        case .noWay(let isShut):
            (title, isClosed) = ("No way there", isShut)
            text =
                isShut
                ? "We know no way that avoids the closed part." : "The two trails aren’t joined on our map."
        }
    }
}

/// A row in the list to build a route from.
struct ChoiceText {
    var title: String
    var text: String
    var isClosed = false

    init(title: String, text: String) { (self.title, self.text) = (title, text) }

    init(_ start: RouteBuilder.Start, of hike: Hike, number: Int) {
        switch start.kind {
        case .parking(let name):
            title = name ?? "Parking"
            text = start.distance < 30 ? "On the trail" : "\(Units.short(start.distance)) from the trail"
        case .endOfTrail: (title, text) = ("End \(number) of the trail", hike.name)
        case .junction: (title, text) = ("Junction \(number)", hike.name)
        case .trail: (title, text) = ("A place on the trail", hike.name)
        }
        if let place = hike.start, [.endOfTrail, .junction, .trail].contains(start.kind) {
            let away = place.distance(to: start.coordinate)
            if away > 100 {
                text += ", \(Units.short(away)) \(Units.direction(place.bearing(to: start.coordinate))) of the start"
            }
        }
    }

    /// - Parameter of: How many hikes the route uses so far.
    init(_ choice: RouteBuilder.Choice, of hikes: Int) {
        title = "\(Units.direction(choice.bearing).capitalized), \(Units.short(choice.length))"
        let end =
            switch choice.end {
            case .junction(let ways): "To a junction of \(ways) trails"
            case .endOfTrail: "To the end of the trail"
            case .start: "To where the route starts"
            case .closedPart: "Up to a closed part"
            }
        text = [end, choice.isBack ? "the way you came" : nil, choice.hikes.first.map { "on \($0)" }]
            .compactMap(\.self).joined(separator: ", ")
        if let refusal = choice.refusal {
            isClosed = true
            title += ". \(RefusalText(refusal).title)"
            if case .closed(let reasons) = refusal { text = reasons.map(NoticeText.sentence).joined(separator: " ") }
        }
    }
}
