import SwiftUI
import TrailKit

/// How much daylight is left, and whether that is enough for the walk.
struct DaylightBlock: View {
    let hike: Hike
    let time: TimeForecast?
    /// `HikeCautions` on the same page already says that the walk would end in the dark.
    var isToldAbove = false

    var body: some View {
        // The mark is there also where no parking is known, and a mile more or less changes nothing.
        if let place = hike.start ?? hike.mark {
            TimelineView(.everyMinute) { now in
                if let text = DaylightText(at: place, now: now.date, time: time?.time) {
                    PageBlock("Daylight") {
                        if text.isDark || text.warning != nil && !isToldAbove {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                MarkSign(mark: "!", color: .care)
                                Text([text.text, isToldAbove ? nil : text.warning].compactMap(\.self).joined(separator: " "))
                                    .foregroundStyle(.ink)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(.careGround, in: .rect(cornerRadius: 14))
                        } else {
                            Text(text.text).foregroundStyle(.ink)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("daylight")
                }
            }
        }
    }
}
