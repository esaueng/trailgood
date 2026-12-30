import SwiftUI
import TrailKit

/// A trail in a list as a small picture of its own map, by DESIGN.md: only its line, and one large sign where it is closed.
///
/// It is drawn once, not on the main thread and from the rough line that is in memory anyway. After that it is only a picture, so
/// that the list scrolls on the slowest watch.
struct RowMap: View {
    let subject: Subject
    /// Points, on each side.
    let side: Double
    @State private var drawn: (key: String, image: CGImage)?
    @Environment(\.displayScale) private var scale

    struct Subject: Sendable {
        /// The same for the same picture.
        let key: String
        let isClosed: Bool
        fileprivate let lines: @Sendable () -> Hike.Drawn

        /// - Parameter edition: The one that the hike is from. With another one its old closures would stay under the key of the new.
        init(_ hike: Hike, in edition: Int) {
            key = "\(hike.id)-\(edition)"
            isClosed = hike.access.status == .closed
            lines = {
                var drawn = hike.drawn
                // All of it, or a part that nobody can place: then nothing looks like a way to follow.
                if hike.access.status == .closed { (drawn.other, drawn.closed) = (drawn.closed, []) }
                return drawn
            }
        }

        /// - Parameter isReady: It can be walked, as far as the watch has looked by now.
        init(_ route: Route, isReady: Bool, in edition: Int) {
            key = "\(route.id)-\(route.savedAt)-\(isReady)-\(edition)"
            isClosed = false
            lines = {
                var drawn = Hike.Drawn()
                if isReady { drawn.walk = [route.line] } else { drawn.other = [route.line] }
                return drawn
            }
        }
    }

    var body: some View {
        let key = "\(subject.key)-\(Int(side))"
        let image = drawn.flatMap { $0.key == key ? $0.image : nil } ?? RowMaps.kept(key)
        RoundedRectangle(cornerRadius: 10).fill(Color(hex: Shade.land.dark))
            .overlay { if let image { Image(decorative: image, scale: scale) } }
            .overlay {
                if subject.isClosed {
                    ZStack {
                        Sign.closed.image.frame(width: side * 0.62, height: side * 0.62)
                            .foregroundStyle(Color(hex: Shade.mapEdge.dark))
                        RoundedRectangle(cornerRadius: 1).fill(Color(hex: Shade.mapEdge.dark))
                            .frame(width: side * 0.4, height: side * 0.2)
                        Sign.closed.image.frame(width: side * 0.5, height: side * 0.5).foregroundStyle(.stop)
                    }
                }
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
            .task(id: key) {
                if drawn?.key == key { return }
                if let image = await RowMaps.image(of: subject, key, side: side, scale: scale) { drawn = (key, image) }
            }
    }
}

/// The last small maps. Each takes some 30 KB.
@MainActor
private enum RowMaps {
    private final class Kept {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let cache = {
        let cache = NSCache<NSString, Kept>()
        cache.countLimit = 50
        return cache
    }()

    static func kept(_ key: String) -> CGImage? { cache.object(forKey: key as NSString)?.image }

    /// Nil when its row is gone by then.
    static func image(of subject: RowMap.Subject, _ key: String, side: Double, scale: Double) async -> CGImage? {
        if let image = kept(key) { return image }
        guard let image = await draw(subject, side: side, scale: scale) else { return nil }
        cache.setObject(Kept(image), forKey: key as NSString)
        return image
    }

    /// As wide as on a large map of the watch, times this.
    private nonisolated static let thin = 1.3 * 0.6

    @concurrent
    private static func draw(_ subject: RowMap.Subject, side: Double, scale: Double) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let lines = subject.lines()
        let all = (lines.walk + lines.other + lines.closed).joined()
        guard let first = all.first else { return nil }
        let narrow = cos(first.latitude * .pi / 180)
        var box = CGRect.null
        func flat(_ place: Coordinate) -> CGPoint {
            CGPoint(x: (place.longitude - first.longitude) * narrow, y: place.latitude - first.latitude)
        }
        for place in all { box = box.union(CGRect(origin: flat(place), size: .zero)) }
        let pixels = (side * scale).rounded()
        guard pixels > 0, pixels < 1000,
            let context = CGContext(
                data: nil, width: Int(pixels), height: Int(pixels), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let room = side - 11
        // A trail straight north is as wide as nothing.
        let zoom = room / max(box.width, box.height, 0.0005)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        func stroke(_ parts: [[Coordinate]], _ line: MapLine) {
            guard !parts.isEmpty else { return }
            let path = CGMutablePath()
            for part in parts where part.count >= 2 {
                path.addLines(
                    between: part.map {
                        let place = flat($0)
                        return CGPoint(
                            x: side / 2 + (place.x - box.midX) * zoom, y: side / 2 + (place.y - box.midY) * zoom)
                    })
            }
            func draw(_ color: Int, _ width: Double, _ dash: [Double]) {
                context.setStrokeColor(
                    red: Double(color >> 16 & 0xFF) / 255, green: Double(color >> 8 & 0xFF) / 255,
                    blue: Double(color & 0xFF) / 255, alpha: 1)
                context.setLineWidth(width * thin)
                context.setLineDash(phase: 0, lengths: dash.map { $0 * thin })
                context.addPath(path)
                context.strokePath()
            }
            if line.edge > 0 { draw(line.edgeColor.dark, line.edge, []) }
            draw(line.color.dark, line.width, line.dots.map { [0, $0] } ?? line.dash)
        }
        stroke(lines.other, .other)
        stroke(lines.otherDots, .otherDots)
        stroke(lines.walk, .walk)
        stroke(lines.walkDots, .walkDots)
        stroke(lines.closed, .closed)
        return context.makeImage()
    }
}
