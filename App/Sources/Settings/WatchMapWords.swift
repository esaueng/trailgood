import TrailKit

/// How it stands with the maps from close up on the watch. What the watch has is only what it has said.
struct WatchMapWords: Equatable {
    let value: String
    let text: String?
    /// What the switch says of them.
    let wish: String

    private static let none = "None"

    /// - Parameters:
    ///   - isOn: Whether the hiker wants them there.
    ///   - connection: What this iPhone has now.
    init(_ state: MapSender.State, isOn: Bool, pause: MapSender.Pause?, connection: Connection.Kind) {
        var size: Int?
        switch state {
        case .notPublished:
            (value, text) = (
                "Not out yet", "Until then your watch shows Michigan with the main roads, water and parks."
            )
        case .unknown:
            (value, text) = ("Not known yet", "Open the newest TrailGood on your watch once.")
        case .known(let known):
            size = known.bytes
            value =
                known.there == 0
                ? Self.none
                : known.there == known.regions
                    ? "All of Michigan" : "\(known.there) of \(known.regions) regions"
            text =
                isOn ? Self.next(known, pause, connection) : known.there == 0 ? nil : "They go once your watch is near."
        }
        let all = size.map { "All of Michigan, \(Units.size($0))." } ?? "All of Michigan."
        wish =
            "\(all) \(isOn ? "They come by themselves, only on Wi\u{2011}Fi." : "Your watch has none while this is off.")"
    }

    /// What it waits for. Nil when there is nothing to wait for.
    private static func next(
        _ known: MapSender.State.Known, _ pause: MapSender.Pause?, _ connection: Connection.Kind
    ) -> String? {
        if known.isWhole { return nil }
        let missing = known.regions - known.there + known.older
        if known.aside > 0, known.aside == missing {
            return known.older > 0 || known.there > 0
                ? "Your watch couldn’t open the rest. It goes on with what it has." : "Your watch couldn’t open them."
        }
        if let bytes = known.bytesToFree {
            return "Your watch is too full. The next one needs \(Units.size(bytes)) more there."
        }
        if known.givenUp > 0 {
            // Others can still come, but nobody can say that the rest does.
            let which =
                known.givenUp < missing ? "some" : missing < known.regions || known.older > 0 ? "the rest" : "them"
            return
                "This iPhone has sent \(which) \(MapSender.mostTimes) times. Your watch hasn’t said that it has them."
        }
        switch pause {
        case .hike?: return "The rest comes after the hike."
        case .lowPower?: return "Waiting until Low Power Mode is off."
        case nil: break
        }
        if connection != .wifi { return "Waiting for Wi\u{2011}Fi" }
        return known.older > 0 ? "Newer ones are on their way." : "The rest comes while your watch is near."
    }
}
