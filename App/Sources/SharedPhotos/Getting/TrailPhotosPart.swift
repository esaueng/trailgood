import MapLibre
import TrailKit
import UIKit

extension MapScene {
    /// Photos of other hikers, along the trail whose page is open.
    struct TrailPhotos: Equatable {
        var photos: [PlacedPhoto]
    }
}

/// A small quiet sign for each place with photos of other hikers. The hiker's own ones are round pictures. Names of trails, closures, parking
/// and the start come first: where there is no room for both, this one is left out.
final class TrailPhotosPart: MapPart {
    static let layer = "trail-photos"
    /// From one sign to the next at least, points.
    private static let apart = 50.0
    /// Farther out than this, m for each point, there are none.
    private static let farthest = exp2(4.5)

    private var source: MLNShapeSource?
    private var photos: [PlacedPhoto] = []
    private var marks: [PhotoMark] = []
    /// How many meters a point was when the marks were made.
    private var metres: Double?

    func add(to style: MapLayers) {
        style.style.setImage(MapLook.photoSign(dark: style.isDark), forName: "trail-photo")
        let source = style.source(Self.layer)
        let layer = MapLook.symbols(Self.layer, source, image: "trail-photo")
        // How many there are, next to it.
        layer.text = NSExpression(forKeyPath: "count")
        layer.textFontNames = NSExpression(forConstantValue: ["Noto Sans Medium"])
        layer.textFontSize = NSExpression(forConstantValue: 13)
        layer.textAnchor = NSExpression(forConstantValue: "left")
        layer.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0.95, dy: 0)))
        layer.textColor = NSExpression(forConstantValue: UIColor.soft.side(dark: style.isDark))
        layer.textHaloColor = NSExpression(forConstantValue: MapLook.land.side(dark: style.isDark))
        layer.textHaloWidth = NSExpression(forConstantValue: 2)
        layer.textOptional = NSExpression(forConstantValue: true)
        style.add(layer)
        self.source = source
        show()
    }

    func styleGoes() { source = nil }

    func draw(_ scene: MapScene) {
        let new = scene.trailPhotos?.photos ?? []
        guard new != photos else { return }
        photos = new
        group()
    }

    /// As the hiker's own ones do it: the groups change in steps, so that nothing flickers under two fingers.
    func see(metres: Double) {
        guard metres > 0 else { return }
        let step = exp2((log2(metres) * 2).rounded(.up) / 2)
        guard step != self.metres else { return }
        self.metres = step
        group()
    }

    private func group() {
        let new = metres.flatMap { metres in
            metres > Self.farthest || photos.isEmpty ? nil : PhotoMark.all(photos, apart: Self.apart * metres)
        }
        guard new ?? [] != marks else { return }
        marks = new ?? []
        show()
    }

    private func show() {
        source?.shape = MLNShapeCollectionFeature(
            shapes: marks.map { mark in
                let point = MLNPointFeature()
                point.coordinate = mark.place.location
                point.attributes = [
                    "id": mark.photos.first ?? "", "count": mark.photos.count > 1 ? "\(mark.photos.count)" : "",
                ]
                return point
            })
    }

    /// The first photo of the sign under a finger. One that was left out can't be meant.
    func photo(under finger: CGPoint, in view: MLNMapView) -> ListedPhoto.ID? {
        guard !marks.isEmpty else { return nil }
        let box = CGRect(origin: finger, size: .zero).insetBy(dx: -Finger.reach, dy: -Finger.reach)
        func away(_ mark: any MLNFeature) -> Double {
            let place = view.convert(mark.coordinate, toPointTo: view)
            return hypot(place.x - finger.x, place.y - finger.y)
        }
        return view.visibleFeatures(in: box, styleLayerIdentifiers: [Self.layer])
            .min { away($0) < away($1) }?.attribute(forKey: "id") as? String
    }
}

extension MapLook {
    /// A camera in the color of quiet words, on an edge of land, as names have it.
    static func photoSign(dark: Bool) -> UIImage {
        let box = CGRect(x: 0, y: 0, width: 24, height: 20)
        return UIGraphicsImageRenderer(size: box.size).image { _ in
            let body = UIBezierPath(roundedRect: CGRect(x: 3.5, y: 5.5, width: 17, height: 11.5), cornerRadius: 2.5)
            let top = UIBezierPath()
            top.move(to: CGPoint(x: 8, y: 6))
            top.addLine(to: CGPoint(x: 9.5, y: 3.2))
            top.addLine(to: CGPoint(x: 14.5, y: 3.2))
            top.addLine(to: CGPoint(x: 16, y: 6))
            top.close()
            let edge = land.side(dark: dark)
            for path in [body, top] {
                (path.lineWidth, path.lineJoinStyle) = (4, .round)
                edge.setStroke()
                path.stroke()
            }
            UIColor.soft.side(dark: dark).setFill()
            for path in [body, top] { path.fill() }
            edge.setFill()
            UIBezierPath(ovalIn: CGRect(x: 8.4, y: 7.6, width: 7.2, height: 7.2)).fill()
            UIColor.soft.side(dark: dark).setFill()
            UIBezierPath(ovalIn: CGRect(x: 10.1, y: 9.3, width: 3.8, height: 3.8)).fill()
        }
    }
}
