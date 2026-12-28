import MapLibre
import UIKit

/// Rain on a MapLibre map. It lies under the names and the trails, if the map says where those begin.
@MainActor
enum RainLayer {
    private static let id = "rain"
    /// How long it takes to come and to go, s.
    static let fade = 0.4

    /// Shows a step in place of the one before. Nil takes the rain off the map.
    ///
    /// - Parameter layer: The lowest that stays over the rain. Without one the rain is on top.
    static func show(_ picture: RainPicture?, in style: MLNStyle, below layer: MLNStyleLayer? = nil) {
        guard let picture else {
            if let old = style.layer(withIdentifier: id) { style.removeLayer(old) }
            if let old = style.source(withIdentifier: id) { style.removeSource(old) }
            return
        }
        let image = UIImage(cgImage: picture.image)
        if let source = style.source(withIdentifier: id) as? MLNImageSource {
            (source.coordinates, source.image) = (picture.quad, image)
            setOpacity(1, in: style)
            return
        }
        let source = MLNImageSource(identifier: id, coordinateQuad: picture.quad, image: image)
        style.addSource(source)
        let rain = MLNRasterStyleLayer(identifier: id, source: source)
        // The next hour is another picture, and not one that grows out of this one.
        rain.rasterFadeDuration = NSExpression(forConstantValue: 0)
        if !UIAccessibility.isReduceMotionEnabled {
            rain.rasterOpacityTransition = MLNTransition(duration: fade, delay: 0)
            rain.rasterOpacity = NSExpression(forConstantValue: 0)
            // It only fades from what was drawn once.
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                setOpacity(1, in: style)
            }
        }
        if let layer { style.insertLayer(rain, below: layer) } else { style.addLayer(rain) }
    }

    /// Before it is taken off.
    static func fadeOut(in style: MLNStyle) { setOpacity(0, in: style) }

    private static func setOpacity(_ opacity: Double, in style: MLNStyle) {
        (style.layer(withIdentifier: id) as? MLNRasterStyleLayer)?.rasterOpacity = NSExpression(
            forConstantValue: opacity)
    }
}

extension RainPicture {
    /// Its corners as MapLibre wants them.
    var quad: MLNCoordinateQuad {
        let all = corners.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        return MLNCoordinateQuad(topLeft: all[0], bottomLeft: all[3], bottomRight: all[2], topRight: all[1])
    }
}
