import SwiftUI
import TrailKit

/// How much daylight is left, and whether that is enough for the walk.
struct DaylightBlock: View {
    let hike: Hike
    let time: TimeForecast?

    var body: some View {
        // The mark is there also where no parking is known, and a mile more or less changes nothing.
        if let place = hike.start ?? hike.mark {
            TimelineView(.everyMinute) { now in
                if let text = DaylightText(at: place, now: now.date, time: time) {
                    PageBlock("Daylight") {
                        if text.isTooLate {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                MarkSign(mark: "!", color: .care)
                                Text(text.text).foregroundStyle(.ink)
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

/// What to say about it, worked out on the phone from the place and the clock.
struct DaylightText: Equatable {
    let text: String
    /// Someone who starts now would end in the dark.
    let isTooLate: Bool

    init?(at place: Coordinate, now: Date, time: TimeForecast?) {
        guard let today = Daylight(on: now, at: place) else { return nil }
        func clock(_ date: Date) -> String {
            // To 5 minutes, and never later than it is.
            Units.clock((date.timeIntervalSince1970 / 300).rounded(.down) * 300)
        }
        if now >= today.lastLight || now < today.firstLight {
            let morning = now < today.firstLight ? today : Daylight(on: now.addingTimeInterval(86_400), at: place)
            guard let light = morning?.firstLight else { return nil }
            (text, isTooLate) = ("It’s dark now. It gets light at about \(clock(light)).", true)
            return
        }
        let left = today.lastLight.timeIntervalSince(now)
        // Rounded down, as too little daylight is worse than too much.
        let step = left > 3600 ? 900.0 : 300
        let rounded = (left / step).rounded(.down) * step
        let dark = "Dark at about \(clock(today.lastLight))."
        let leaves = rounded < 300 ? "That’s in a few minutes." : "That leaves \(Units.duration(hours: rounded / 3600))."
        if let time, time.time > left {
            isTooLate = true
            text = "\(dark) \(leaves) The walk takes about \(Units.duration(hours: time.time / 3600)), so it would end in the dark."
        } else {
            (text, isTooLate) = ("\(dark) \(leaves)", false)
        }
    }
}
