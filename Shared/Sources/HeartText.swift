import Foundation
import TrailKit

/// The heart rate during a hike, as both apps show it and VoiceOver reads it. Only the number: what it means for the hiker is not
/// for TrailGood to say.
struct HeartText: Hashable {
    static let name = "heart rate"

    /// "128", or a dash when there is none, or none new enough to be the heart rate now.
    let number: String
    /// "Heart rate, 128 beats a minute".
    let spoken: String

    /// - Parameter heart: Nil when it isn't known here any more.
    init(_ heart: HeartRate?, at now: Double) {
        let beats = heart.flatMap { $0.isCurrent(at: now) ? Self.whole($0.beats) : nil }
        number = beats ?? "–"
        spoken = beats.map { "Heart rate, \($0) beats a minute" } ?? "Heart rate not known now"
    }

    static func whole(_ beats: Double) -> String { beats.formatted(.number.precision(.fractionLength(0))) }
}
