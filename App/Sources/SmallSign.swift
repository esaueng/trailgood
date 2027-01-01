import TrailKit

/// What the small sign says. There is none for anything that is wrong, that the hiker has to do, or that is about a closure.
struct SmallSign: Equatable {
    let tone: BandText.Tone
    let sign: Sign?
    let turn: Double
    let title: String
    /// Nil where the numbers on the sheet say it all.
    var text: String?
    /// It leads back, or a turn is near.
    var leads = false
    /// The text is under the title.
    var isHigh = false

    init?(_ guidance: Guidance, _ band: BandText) {
        let isOwnWay = if case .onOwnWay = guidance.now { true } else { false }
        guard band.tone == .green || isOwnWay, guidance.caution == nil, guidance.closedNearby == nil,
            !guidance.isNearClosed
        else {
            return nil
        }
        (tone, sign, turn, title) = (band.tone, band.sign, band.turn, band.title)
        let hasWayBack = guidance.wayBack != nil
        // That a closed part is in the way is no small thing.
        if !hasWayBack, guidance.hasClosedPart, !isOwnWay { return nil }
        switch guidance.now {
        case .wayBack: (text, leads, isHigh) = ("Follow the yellow line", true, true)
        case .onRoute, .onTrail:
            if !hasWayBack {
                (text, isHigh) = ("We know no way back along the trail.", true)
            } else if guidance.isAtStart {
                text = "You’re at the start"
            } else if case .onRoute(let place) = guidance.now {
                text = Units.share(left: place.left, of: place.total)
            }
            // The sign and the words of a turn are larger, and close to it there is nothing else to know.
            if let next = guidance.turn {
                isHigh = true
                // The hiker knows that, and with large text it covers the map.
                if guidance.isAtStart { text = nil }
                if next.isNear {
                    leads = true
                    if let line = TurnWords(next).line { text = line.hasSuffix(".") ? String(line.dropLast()) : line }
                }
            }
        case .onOwnWay(let toStart):
            if let toStart {
                (text, isHigh) = (BandText.start(toStart), true)
            } else if guidance.isAtStart {
                text = "You’re at the start"
            }
        default: return nil
        }
    }
}
