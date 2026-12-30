import CoreGraphics
import CoreText
import Foundation
import TrailKit

/// A name on the full map: a picture that moves with the map, and is never turned or stretched.
struct MapName: Identifiable, Sendable {
    let id: String
    let text: String
    /// A city, a town or a village.
    let isTown: Bool
    let place: WorldPoint
    /// Points.
    let size: CGSize
    /// From its place to its upper left corner, points.
    let corner: CGPoint
    let picture: CGImage

    func frame(in camera: MapCamera, _ size: CGSize) -> CGRect {
        let point = camera.point(place, in: size)
        return CGRect(origin: CGPoint(x: point.x + corner.x, y: point.y + corner.y), size: self.size)
    }
}

/// How the name of a trail reads on the map.
struct MapTrailName: Sendable {
    let name: String
    /// What to know of it first, such as that it is closed.
    let note: String?
}

/// Something that would like to have its name on the map.
struct MapNameWish {
    enum Mark { case peak, camp, parking, dot }
    struct Style: Hashable {
        var size: Double
        var color: Int
        /// Around the letters, so that they stand out from what is under them.
        var edge = 0x121814
        /// As a small sign, as on the road.
        var isSign = false
    }

    var text: String
    /// Under it, a little smaller.
    var note: String?
    var style: Style
    var mark: Mark?
    /// The lowest is the first to get its room.
    var order: Double
    var place: WorldPoint
    /// Under its place, and not on it.
    var isBelow = false
    /// A city, a town or a village.
    var isTown = false

    /// The same name can be on a map more than once, but not close to itself.
    var key: String { "\(style.isSign ? "#" : "")\(text)|\(note ?? "")" }
}

// MARK: What has a name

extension MapNameWish {
    static let ink = 0xF1F6F4
    static let soft = 0xBACACC
    static let blue = 0x9FD0EE
    static let waterEdge = 0x0E2C3F
    static let park = 0xCDBF95
    static let camp = 0xF7E4C6
    static let trail = 0xB9F0D2

    /// A place, a lake or whatever else is a point in the files. Nil when it isn't named from so far away.
    init?(_ kind: MapTile.Kind, _ name: String?, rank: UInt8?, at place: WorldPoint, zoom: Double) {
        let rank = Double(rank ?? 0) / 2
        func wish(
            _ size: Double, _ color: Int, _ order: Double, edge: Int = 0x121814, mark: Mark? = nil
        ) -> MapNameWish? {
            guard let name else { return nil }
            return MapNameWish(
                text: name, style: Style(size: size, color: color, edge: edge), mark: mark, order: order, place: place,
                isBelow: mark != nil)
        }
        let made: MapNameWish? =
            switch kind {
            case .state: zoom < 6.8 ? wish(13, Self.soft, 90) : nil
            case .city: wish(zoom < 7 ? 13 : 15, Self.ink, -rank)
            case .town: zoom >= 7.6 || rank >= 7 ? wish(14, Self.ink, 10 - rank) : nil
            case .village: zoom >= 9.5 ? wish(13, Self.ink, 20 - rank) : nil
            case .hamlet: zoom >= 11 ? wish(13, Self.ink, 40 - rank) : nil
            case .neighborhood: zoom >= 13 ? wish(12.5, Self.soft, 50 - rank) : nil
            case .locality: zoom >= 13 ? wish(12.5, Self.soft, 48 - rank) : nil
            case .water, .lakeName: wish(12.5, Self.blue, 32, edge: Self.waterEdge)
            case .parkName: zoom > 7.5 && zoom < 14 ? wish(12.5, Self.park, 28) : nil
            case .peak: zoom > 12 ? wish(12, Self.ink, 41, mark: .peak) : nil
            case .camp: zoom > 12 ? wish(12, Self.camp, 42, mark: .camp) : nil
            case .parking: zoom > 14.5 ? wish(12, Self.soft, 46, mark: .parking) : nil
            case .ranger: zoom > 13 ? wish(12, Self.camp, 43, mark: .dot) : nil
            default: nil
            }
        guard let made else { return nil }
        self = made
        isTown = [.city, .town, .village, .hamlet].contains(kind)
        if zoom < 8, kind != .water, kind != .state, !MapCamera.isInState(place) {
            return nil
        }
    }

    /// A road or a river, by how far it can be seen, points.
    init?(line kind: MapTile.Kind, _ name: String, length: Double, at place: WorldPoint, zoom: Double) {
        switch kind {
        case .highway, .major:
            if let number = Self.roadNumber(name) {
                guard zoom > 9.5, length > 30 else { return nil }
                self.init(
                    text: number, style: Style(size: 11, color: Self.ink, isSign: true), order: 60, place: place)
            } else {
                guard zoom > 13.4, length > 60 else { return nil }
                self.init(text: name, style: Style(size: 12, color: 0xD5DCD8), order: 65, place: place)
            }
        case .minor:
            guard zoom > 14.6, length > 60 else { return nil }
            self.init(text: name, style: Style(size: 12, color: 0xC2CBC6), order: 70, place: place)
        case .river, .stream:
            guard zoom > (kind == .river ? 11.5 : 12.5), length > 60 else { return nil }
            self.init(
                text: name, style: Style(size: 12, color: Self.blue, edge: Self.waterEdge), order: 55, place: place)
        default: return nil
        }
    }

    /// - Parameter length: How large the trail is on the screen, points. A long one is named before a short one.
    init(trail: MapTrailName, length: Double, at place: WorldPoint) {
        self.init(
            text: trail.name, note: trail.note, style: Style(size: 12.5, color: Self.trail),
            order: 36 - min(max(length, 0) / 100, 5), place: place, isBelow: true)
    }

    /// `M 72;US 23` is the M 72 on its sign. Nil for a road with a name.
    static func roadNumber(_ name: String) -> String? {
        let first = name.prefix { $0 != ";" }
        let letters = first.prefix { $0.isASCII && $0.isUppercase }
        var rest = first.dropFirst(letters.count)
        if let sign = rest.first, sign == " " || sign == "-" { rest = rest.dropFirst() }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(letters.count), (1...4).contains(digits.count), first.count <= 9 else { return nil }
        let end = rest.dropFirst(digits.count)
        guard end.isEmpty || end.first == " " || end.count == 1 else { return nil }
        return String(first)
    }
}

// MARK: Room for each

enum MapNameLayout {
    /// How far apart the same name is, points.
    private static let apart = 150.0
    /// Names that are there already go first, so that they don't jump about while the map moves.
    private static let kept = 8.0

    /// Which names there is room for, the most important first. None lies over another or is cut by the edge of the screen.
    ///
    /// - Parameters:
    ///   - taken: What has to stay clear, in points of the screen.
    ///   - shown: The names that are there now.
    ///   - most: So many are enough.
    static func names(
        _ wishes: [MapNameWish], in camera: MapCamera, _ size: CGSize, clear taken: [CGRect], shown: Set<String>,
        most: Int = 24, picture: (MapNameWish) -> (image: CGImage, size: CGSize)?
    ) -> [MapName] {
        var taken = taken
        var names: [MapName] = []
        var places: [String: [CGPoint]] = [:]
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
        func order(_ wish: MapNameWish) -> Double { wish.order - (shown.contains(wish.key) ? kept : 0) }
        let sorted = wishes.sorted {
            (order($0), $0.text, $0.place.x, $0.place.y) < (order($1), $1.text, $1.place.x, $1.place.y)
        }
        for wish in sorted {
            guard names.count < most else { break }
            let point = camera.point(wish.place, in: size)
            guard screen.contains(point),
                places[wish.key, default: []].allSatisfy({ hypot($0.x - point.x, $0.y - point.y) > apart }),
                let (image, own) = picture(wish)
            else { continue }
            var corner = CGPoint(x: -own.width / 2, y: wish.isBelow ? (wish.mark == nil ? 5 : -6) : -own.height / 2)
            // A town at the edge has its name beside its middle. Of all Michigan, Detroit is one.
            if wish.isTown {
                let left = max(screen.minX - point.x - corner.x, 0)
                let right = max(point.x + corner.x + own.width - screen.maxX, 0)
                corner.x += left > 0 ? left : -right
            }
            // And where another name is in the way, above or below it.
            let aside = wish.isTown ? [0, -own.height / 2 - 3, own.height / 2 + 3] : [0]
            let ways = aside.map { CGPoint(x: corner.x, y: corner.y + $0) }
            func frame(_ corner: CGPoint) -> CGRect {
                CGRect(origin: CGPoint(x: point.x + corner.x, y: point.y + corner.y), size: own)
            }
            let free = ways.first { way in
                screen.contains(frame(way)) && !taken.contains { $0.intersects(frame(way)) }
            }
            guard let corner = free else { continue }
            taken.append(frame(corner))
            places[wish.key, default: []].append(point)
            names.append(
                MapName(
                    id: "\(wish.key)|\(places[wish.key, default: []].count)", text: wish.text, isTown: wish.isTown,
                    place: wish.place, size: own,
                    corner: corner, picture: image))
        }
        return names
    }
}

// MARK: Letters

/// Sets names in the app's own type.
struct MapLetters {
    var scale = 2.0

    /// A long name takes two rows, as even as they can be.
    static func rows(_ name: String) -> [String] {
        let words = name.split(separator: " ")
        guard name.count >= 15, words.count > 1 else { return [name] }
        let ways = (1..<words.count).map { cut in
            [words[..<cut].joined(separator: " "), words[cut...].joined(separator: " ")]
        }
        return ways.min { max($0[0].count, $0[1].count) < max($1[0].count, $1[1].count) } ?? [name]
    }

    private static func font(_ size: Double) -> CTFont {
        CTFontCreateWithName("NationalPark-SemiBold" as CFString, size, nil)
    }

    func picture(_ wish: MapNameWish) -> (image: CGImage, size: CGSize)? {
        let style = wish.style
        var rows = Self.rows(wish.text).map { (text: $0, size: style.size, color: style.color) }
        if let note = wish.note { rows.append((note, style.size - 1, 0xFF9A90)) }
        let lines = rows.map { row in
            let words = NSAttributedString(
                string: row.text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): Self.font(row.size),
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ])
            let line = CTLineCreateWithAttributedString(words)
            return (line: line, width: CTLineGetTypographicBounds(line, nil, nil, nil), row: row)
        }
        let edge = style.isSign ? 0 : 1.7
        let mark = wish.mark == nil ? 0 : 12.0
        let (sideways, up) = style.isSign ? (5.0, 2.5) : (edge + 0.5, edge)
        let high = rows.reduce(0) { $0 + $1.size * 1.05 }
        let wide = min((lines.map(\.width).max() ?? 0) + 2 * sideways, 400)
        let size = CGSize(width: ceil(max(wide, mark)), height: ceil(high + 2 * up + mark))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        if style.isSign {
            let box = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let path = CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)
            context.setFillColor(MapPainter.color(0x2C3733))
            context.setStrokeColor(MapPainter.color(0xA9B5AE))
            context.setLineWidth(1)
            context.addPath(path)
            context.drawPath(using: .fillStroke)
        }
        context.setLineJoin(.round)
        var top = size.height - up - mark
        for (line, width, row) in lines {
            // Capital letters are 0.7 of the size high, so this is the middle of the row.
            let place = CGPoint(x: (size.width - width) / 2, y: top - row.size * (0.525 + 0.35))
            if edge > 0 {
                context.setTextDrawingMode(.stroke)
                context.setLineWidth(edge * 2)
                context.setStrokeColor(MapPainter.color(style.edge))
                context.textPosition = place
                CTLineDraw(line, context)
            }
            context.setTextDrawingMode(.fill)
            context.setFillColor(MapPainter.color(row.color))
            context.textPosition = place
            CTLineDraw(line, context)
            top -= row.size * 1.05
        }
        if let mark = wish.mark {
            draw(mark, style, at: CGPoint(x: size.width / 2, y: size.height - 6), in: context)
        }
        return context.makeImage().map { ($0, size) }
    }

    private func draw(_ mark: MapNameWish.Mark, _ style: MapNameWish.Style, at place: CGPoint, in context: CGContext) {
        let path = CGMutablePath()
        switch mark {
        case .peak, .camp:
            path.addLines(between: [
                CGPoint(x: place.x - 5, y: place.y - 4), CGPoint(x: place.x, y: place.y + 5),
                CGPoint(x: place.x + 5, y: place.y - 4),
            ])
            path.closeSubpath()
        case .parking, .dot:
            path.addEllipse(in: CGRect(x: place.x - 3.5, y: place.y - 3.5, width: 7, height: 7))
        }
        context.addPath(path)
        context.setStrokeColor(MapPainter.color(style.edge))
        context.setLineWidth(2)
        context.strokePath()
        context.addPath(path)
        context.setFillColor(MapPainter.color(style.color))
        context.fillPath()
        guard mark == .camp else { return }
        // The door of the tent.
        context.addLines(between: [
            CGPoint(x: place.x - 1.8, y: place.y - 4), CGPoint(x: place.x, y: place.y),
            CGPoint(x: place.x + 1.8, y: place.y - 4),
        ])
        context.setFillColor(MapPainter.color(style.edge))
        context.fillPath()
    }
}
