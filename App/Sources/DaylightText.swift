import Foundation
import TrailKit

/// What to say about the daylight that is left, worked out on the phone from the place and the clock.
struct DaylightText: Equatable {
    let text: String
    /// It is dark now.
    let isDark: Bool
    /// Why someone who starts now would end in the dark.
    let warning: String?

    /// - Parameter time: How long the walk takes, s. Nil when nobody knows.
    init?(at place: Coordinate, now: Date, time: TimeInterval?) {
        guard let today = Daylight(on: now, at: place) else { return nil }
        func clock(_ date: Date) -> String {
            // To 5 minutes, and never later than it is.
            Units.clock((date.timeIntervalSince1970 / 300).rounded(.down) * 300)
        }
        if now >= today.lastLight || now < today.firstLight {
            let morning = now < today.firstLight ? today : Daylight(on: now.addingTimeInterval(86_400), at: place)
            guard let light = morning?.firstLight else { return nil }
            (text, isDark, warning) = ("It’s dark now. It gets light at about \(clock(light)).", true, nil)
            return
        }
        let left = today.lastLight.timeIntervalSince(now)
        // Rounded down, as too little daylight is worse than too much.
        let step = left > 3600 ? 900.0 : 300
        let rounded = (left / step).rounded(.down) * step
        let dark = "Dark at about \(clock(today.lastLight))."
        let leaves = rounded < 300 ? "That’s in a few minutes." : "That leaves \(Units.duration(hours: rounded / 3600))."
        (text, isDark) = ("\(dark) \(leaves)", false)
        warning = time.flatMap { time in
            time > left
                ? "The walk takes about \(Units.duration(hours: time / 3600)), so it would end in the dark." : nil
        }
    }
}
