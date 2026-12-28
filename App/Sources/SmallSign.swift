import TrailKit

/// What the small sign says. There is none for anything that is wrong, that the hiker has to do, or that is about a closure.
struct SmallSign: Equatable {
    let sign: Sign?
    let turn: Double
    let title: String
    /// Nil where the numbers on the sheet say it all.
    var text: String?
    /// It leads back.
    var leads = false
    /// The text is under the title.
    var isHigh = false

    init?(_ guidance: Guidance, _ band: BandText) {
        guard band.tone == .green, guidance.caution == nil, guidance.closedNearby == nil, !guidance.isNearClosed else {
            return nil
        }
        (sign, turn, title) = (band.sign, band.turn, band.title)
        let hasWayBack = guidance.wayBack != nil
        // That a closed part is in the way is no small thing.
        if !hasWayBack, guidance.hasClosedPart { return nil }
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
        default: return nil
        }
    }
}
