import MapLibre
import SwiftUI
import TrailKit

/// A hike as a small picture of its own map: the walk in green, or where the hiker walked in blue.
struct SmallMap: View {
    let hike: Hike?
    let pack: OfflinePack
    /// A route over the trails of `hike`.
    var plan: RoutePlan?
    var walked: [[Coordinate]]?
    /// Tells two saved hikes on the same trail apart.
    var id = ""

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale
    @State private var size = CGSize.zero
    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: MapLook.land)
            .overlay { if let image { Image(uiImage: image) } }
            .clipped()
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .task(id: request) {
                guard let request else { return }
                image = await SmallMaps.shared.image(request, pack: pack)
            }
            .accessibilityHidden(true)
    }

    private var request: SmallMaps.Request? {
        guard size.width >= 1, size.height >= 1, hike != nil || walked?.isEmpty == false else { return nil }
        return SmallMaps.Request(
            hike: hike, plan: plan, walked: walked, id: id, size: size, scale: scale, dark: colorScheme == .dark)
    }
}

/// Draws the small maps one after the other, so that a list stays smooth, and keeps them.
@MainActor
final class SmallMaps {
    struct Request: Equatable {
        var hike: Hike?
        var plan: RoutePlan?
        var walked: [[Coordinate]]?
        var id: String
        var size: CGSize
        var scale: Double
        var dark: Bool

        var key: NSString {
            let what =
                walked.map { "\(id) \($0.reduce(0) { $0 + $1.count })" } ?? plan.map { "\($0.id) \($0.route.line.hashValue)" }
                ?? ""
            return "\(hike?.id ?? "") \(what) \(size.width)x\(size.height)@\(scale) \(dark)" as NSString
        }

        static func == (a: Request, b: Request) -> Bool { a.key == b.key }
    }

    static let shared = SmallMaps()
    private let kept = NSCache<NSString, UIImage>()
    private var last: Task<Void, Never>?

    func image(_ request: Request, pack: OfflinePack) async -> UIImage? {
        if let image = kept.object(forKey: request.key) { return image }
        let before = last
        let drawing = Task { () -> UIImage? in
            await before?.value
            // Scrolled away while it waited.
            guard !Task.isCancelled else { return nil }
            return await self.draw(request, pack: pack)
        }
        last = Task { _ = await drawing.value }
        let image = await withTaskCancellationHandler {
            await drawing.value
        } onCancel: {
            drawing.cancel()
        }
        if let image { kept.setObject(image, forKey: request.key) }
        return image
    }

    private func draw(_ request: Request, pack: OfflinePack) async -> UIImage? {
        let size = request.size
        let short = min(size.width, size.height)
        let detail: MapStyle.Detail = short < 90 ? .tiny : .small
        let thin = short < 90 ? 0.6 : short < 200 ? 0.8 : 1
        let shown = request.walked ?? request.plan.map { [$0.route.line] } ?? request.hike?.lines ?? []
        guard let bounds = MLNCoordinateBounds(around: shown.joined()),
            let url = MapStyle.url(of: pack, dark: request.dark, detail: detail)
        else { return nil }

        let options = MLNMapSnapshotOptions(styleURL: url, camera: MLNMapCamera(), size: size)
        let camera = MLNMapCamera(
            lookingAtCenter: Self.middle(of: bounds), acrossDistance: 1000, pitch: 0, heading: 0)
        options.camera = camera
        options.zoomLevel = Self.zoom(bounds, in: size, margin: short < 90 ? 11 : short * 0.15)
        options.scale = request.scale
        options.showsLogo = false
        options.showsAttribution = false
        let snapshotter = MLNMapSnapshotter(options: options)
        let snapshot = await withCheckedContinuation { done in
            snapshotter.start { snapshot, _ in
                // Handed over once, on the main queue.
                nonisolated(unsafe) let snapshot = snapshot
                done.resume(returning: snapshot)
            }
        }
        guard let snapshot else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = request.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            snapshot.image.draw(at: .zero)
            func stroke(_ lines: [[Coordinate]], _ line: MapLook.Line) {
                let path = UIBezierPath()
                for points in lines where points.count >= 2 {
                    path.move(to: snapshot.point(for: points[0].location))
                    for point in points.dropFirst() { path.addLine(to: snapshot.point(for: point.location)) }
                }
                (path.lineCapStyle, path.lineJoinStyle) = (.round, .round)
                path.lineWidth = line.edge * thin
                MapLook.edge.side(dark: request.dark).setStroke()
                path.stroke()
                path.lineWidth = line.width * thin
                if !line.dash.isEmpty {
                    path.setLineDash(line.dash.map { $0 * thin }, count: line.dash.count, phase: 0)
                }
                line.color.side(dark: request.dark).setStroke()
                path.stroke()
            }
            let isClosed = request.hike?.access.status == .closed
            if let walked = request.walked {
                if detail == .small { stroke(request.hike?.lines ?? [], .other) }
                stroke(walked, .walked)
            } else if isClosed {
                stroke(shown, .other)
                MapLook.drawClosedSign(
                    at: CGPoint(x: size.width / 2, y: size.height / 2), size: short * 0.44, dark: request.dark)
            } else if let lines = request.plan?.drawn ?? request.hike?.drawn {
                stroke(lines.other, .other)
                stroke(lines.unknown, .unknown)
                stroke(lines.walk, .walk)
                stroke(lines.closed, .closed)
            }
        }
    }

    // MARK: Where the map stands, in the web's map projection, where the world is one square wide and high

    private static func y(_ latitude: Double) -> Double {
        0.5 - log(tan(.pi / 4 + latitude * .pi / 360)) / (2 * .pi)
    }

    private static func middle(of bounds: MLNCoordinateBounds) -> CLLocationCoordinate2D {
        let middle = (y(bounds.sw.latitude) + y(bounds.ne.latitude)) / 2
        return CLLocationCoordinate2D(
            latitude: atan(sinh(.pi * (1 - 2 * middle))) * 180 / .pi,
            longitude: (bounds.sw.longitude + bounds.ne.longitude) / 2)
    }

    private static func zoom(_ bounds: MLNCoordinateBounds, in size: CGSize, margin: Double) -> Double {
        let wide = (bounds.ne.longitude - bounds.sw.longitude) / 360
        let high = y(bounds.sw.latitude) - y(bounds.ne.latitude)
        let fits = min((size.width - 2 * margin) / max(wide, 1e-9), (size.height - 2 * margin) / max(high, 1e-9))
        // Closer than this there is nothing more to see.
        return min(max(log2(fits / 512), 4), 16)
    }
}
