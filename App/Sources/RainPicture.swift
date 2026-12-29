import CoreGraphics
import Foundation
import TrailKit
import WaterKit

/// One step in time of the rain map: what the radar saw last, or what is expected at an hour.
struct RainStep: Identifiable, Hashable {
    let frame: RainMap.Frame
    /// "Radar, 2:10 PM" or "3 PM". Goes next to the map, as neither is now.
    let title: String

    var id: Date { frame.time }
    var isRadar: Bool { frame.source == .radar }

    init(frame: RainMap.Frame, now: Date) {
        self.frame = frame
        title =
            switch frame.source {
            case .radar: "Radar, \(Units.clock(frame.time.timeIntervalSince1970))"
            case .forecast: Units.hour(frame.time, seenAt: now)
            }
    }
}

/// A step as a picture for the map, which lies on it as it is.
struct RainPicture: Sendable, Equatable {
    let step: RainStep
    let image: CGImage
    /// Its corners on the map: northwest, northeast, southeast, southwest.
    let corners: [Coordinate]
    private let map: RainMap
    private let pixels: Data

    static func == (a: RainPicture, b: RainPicture) -> Bool { a.image === b.image }

    /// "Heavy rain where you are" or "Dry where you are". Of the radar with the time it saw that.
    ///
    /// - Parameter spot: What the place is called, when it isn't where the hiker is.
    func words(at place: Coordinate, _ spot: String = "where you are") -> String {
        let here = Self.words[map.step(at: place, in: step.frame, pixels: pixels)] ?? Self.unseen
        guard step.isRadar else { return "\(here) \(spot)" }
        return "\(here) \(spot), seen at \(Units.clock(step.frame.time.timeIntervalSince1970))"
    }

    private static let unseen = "Not known"
    private static let words: [RainMap.Step: String] = [
        .none: "Dry", .lightRain: "Light rain", .moderateRain: "Rain", .heavyRain: "Heavy rain",
        .lightMix: "Light rain or snow", .moderateMix: "Rain or snow", .heavyMix: "Heavy rain or snow",
        .lightSnow: "Light snow", .moderateSnow: "Snow", .heavySnow: "Heavy snow", .unseen: unseen,
    ]

    // MARK: Colors

    /// For the map and what explains it: red, green, blue and how much covers the map, 0 to 255. On a light map more is darker,
    /// on a dark one brighter, so that it doesn't take a color to tell. Rain with snow or ice is copper, as pink next to the
    /// blue of snow looks the same to whoever doesn't see red and green.
    static func color(of step: RainMap.Step, isDark: Bool) -> (red: Int, green: Int, blue: Int, alpha: Int) {
        switch step {
        case .none: (0, 0, 0, 0)
        case .lightRain: isDark ? (108, 98, 200, 165) : (150, 140, 236, 150)
        case .moderateRain: isDark ? (155, 144, 255, 200) : (104, 88, 214, 185)
        case .heavyRain: isDark ? (221, 215, 255, 225) : (58, 38, 150, 210)
        case .lightMix: isDark ? (176, 104, 52, 165) : (240, 168, 112, 150)
        case .moderateMix: isDark ? (232, 148, 84, 200) : (200, 104, 44, 185)
        case .heavyMix: isDark ? (255, 214, 180, 225) : (122, 58, 16, 210)
        case .lightSnow: isDark ? (64, 130, 170, 165) : (130, 190, 226, 150)
        case .moderateSnow: isDark ? (110, 190, 230, 200) : (52, 138, 190, 185)
        case .heavySnow: isDark ? (205, 240, 255, 225) : (10, 74, 122, 210)
        // Where no radar reaches it isn't dry.
        case .unseen: isDark ? (150, 160, 160, 70) : (90, 100, 100, 60)
        }
    }

    /// Unpacks and colors up to half a million points, so off the main thread.
    @concurrent
    static func make(of step: RainStep, in map: RainMap, isDark: Bool) async -> RainPicture? {
        guard let pixels = try? map.pixels(of: step.frame) else { return nil }
        let table = (0...255).map { byte -> [UInt8] in
            let color = color(of: RainMap.Step(rawValue: UInt8(byte)) ?? .unseen, isDark: isDark)
            // The colors count as much as they cover.
            return [color.red, color.green, color.blue].map { UInt8($0 * color.alpha / 255) } + [UInt8(color.alpha)]
        }
        var bytes = Data(capacity: pixels.count * 4)
        let (width, height) = (step.frame.width, step.frame.height)
        // It thins out towards its edge, where nothing is known any more, and doesn't end in a line. Never over the state.
        let area = map.area
        func flat(_ place: Coordinate) -> (x: Double, y: Double) {
            let sine = sin(place.latitude * .pi / 180)
            return (place.longitude / 360 + 0.5, 0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi))
        }
        let (nw, se) = (
            flat(Coordinate(latitude: area.north, longitude: area.west)),
            flat(Coordinate(latitude: area.south, longitude: area.east))
        )
        let (stateNW, stateSE) = (
            flat(Coordinate(latitude: 48.32, longitude: -90.43)),
            flat(Coordinate(latitude: 41.69, longitude: -82.12))
        )
        func shares(_ size: Int, _ low: Double, _ high: Double, _ from: Double, _ to: Double) -> [Int] {
            let before = (from - low) / (high - low) * Double(size)
            let after = (high - to) / (high - low) * Double(size)
            return (0..<size).map { i in
                guard !UserDefaults.standard.bool(forKey: "mapWithoutAround") else { return 256 }
                let rise = before > 1 ? min(Double(i) / before, 1) : 1
                let fall = after > 1 ? min(Double(size - 1 - i) / after, 1) : 1
                return Int(min(rise, fall) * 256)
            }
        }
        let across = shares(width, nw.x, se.x, stateNW.x, stateSE.x)
        let down = shares(height, nw.y, se.y, stateNW.y, stateSE.y)
        for (i, pixel) in pixels.enumerated() {
            let share = min(across[i % width], down[i / width])
            let color = table[UserDefaults.standard.bool(forKey: "rainAll") ? Int(RainMap.Step.moderateRain.rawValue) : Int(pixel)]
            if share == 256 { bytes.append(contentsOf: color) } else {
                for part in color { bytes.append(UInt8(Int(part) * share / 256)) }
            }
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
            let image = CGImage(
                width: step.frame.width, height: step.frame.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: step.frame.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return RainPicture(
            step: step, image: image,
            corners: [
                (area.north, area.west), (area.north, area.east), (area.south, area.east), (area.south, area.west),
            ].map { Coordinate(latitude: $0.0, longitude: $0.1) }, map: map, pixels: pixels)
    }
}
