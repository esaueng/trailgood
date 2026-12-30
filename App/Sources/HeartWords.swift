import Foundation
import TrailKit

/// What the page of a finished hike says about its heart rate: numbers, and nothing about what they mean for the hiker.
struct HeartWords: Hashable {
    let average: String
    let highest: String
    /// For VoiceOver.
    let averageSpoken: String
    let highestSpoken: String
    /// Nil when it is from nearly all of the hike.
    let part: String?
    /// The chart, for VoiceOver.
    let chart: String

    static let unit = "beats a minute"

    init(_ review: HeartReview) {
        (average, highest) = (HeartText.whole(review.average), HeartText.whole(review.highest.beats))
        averageSpoken = "Average \(average) \(Self.unit)"
        highestSpoken = "Highest \(highest) \(Self.unit)"
        part =
            review.isPartial
            ? "From about \(Units.span(review.measured)) of \(Units.span(review.duration)), so the average isn’t one of the whole hike."
            : nil
        let line = "Heart rate over the hike. Between \(HeartText.whole(review.lowest)) and \(highest) \(Self.unit), "
        chart = line + "highest after \(Units.spoken(Units.span(review.highest.time)))."
    }

    /// What is said in place of numbers. Apple doesn't tell an app that it may not read, so neither does this.
    static func instead(of found: HeartRates.Found) -> [String] {
        switch found {
        case .finding(.review): []
        case .finding(.nothing):
            [
                "Apple Health shows TrailGood no heart rate for this hike.",
                "Maybe none was measured, or it hasn’t arrived from your Apple Watch yet. Or TrailGood isn’t allowed to read it, which Apple doesn’t tell an app.",
                "What was measured is in the Health app, under Heart Rate. What TrailGood may read is in Settings, under Privacy & Security, then Health, then TrailGood.",
            ]
        case .finding(.tooFew):
            [
                "No device has enough measurements of this hike in Apple Health for an average or a chart.",
                "What there is of them is in the Health app, under Heart Rate.",
            ]
        case .unreadable: ["Apple Health can’t be read right now. Open this page again later."]
        }
    }
}
