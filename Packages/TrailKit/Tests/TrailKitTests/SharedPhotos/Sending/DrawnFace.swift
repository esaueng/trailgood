import CoreGraphics

/// A face that Vision takes for one. It is drawn here, and nobody's.
enum DrawnFace {
    private typealias Color = (Double, Double, Double)

    /// - Parameter size: From ear to ear, about.
    static func draw(in context: CGContext, middle: CGPoint, size: Double) {
        func spot(
            _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: Color, _ strength: Double = 1,
            _ hard: Double = 0.9
        ) {
            func shade(_ alpha: Double) -> CGColor {
                CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: alpha)
            }
            let colors = [shade(strength), shade(strength), shade(0)] as CFArray
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, hard, 1])
            else { return }
            context.saveGState()
            context.translateBy(x: middle.x + x * size, y: middle.y + y * size)
            context.scaleBy(x: width * size / 2, y: height * size / 2)
            context.drawRadialGradient(
                gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            context.restoreGState()
        }
        let (hair, skin, shade): (Color, Color, Color) = ((0.15, 0.1, 0.07), (0.82, 0.62, 0.5), (0.5, 0.32, 0.24))
        // Shoulders, hair, neck and head.
        spot(0, -1.35, 2.4, 1.3, (0.2, 0.25, 0.4))
        spot(0, 0.16, 1.1, 1.36, hair)
        spot(0, -0.7, 0.46, 0.7, (0.66, 0.47, 0.37))
        spot(0, -0.03, 0.88, 1.2, skin, 1, 0.93)
        spot(0, 0.3, 0.55, 0.3, (0.95, 0.78, 0.66), 0.7)
        spot(0, 0.55, 0.95, 0.3, hair, 1, 0.7)
        for side in [-1.0, 1] {
            spot(side * 0.33, -0.1, 0.3, 0.9, shade, 0.45)
            // Eye.
            spot(side * 0.19, 0.1, 0.3, 0.2, shade, 0.75, 0.1)
            spot(side * 0.19, 0.2, 0.26, 0.06, hair, 0.9, 0.5)
            spot(side * 0.19, 0.08, 0.18, 0.075, (0.93, 0.92, 0.9), 1, 0.85)
            spot(side * 0.19, 0.082, 0.08, 0.08, (0.2, 0.12, 0.08), 1, 0.8)
            spot(side * 0.19 + 0.015, 0.1, 0.02, 0.02, (1, 1, 1))
            spot(side * 0.19, 0.115, 0.2, 0.03, (0.15, 0.08, 0.06), 0.9, 0.5)
            // Cheek and nose.
            spot(side * 0.22, -0.15, 0.24, 0.2, (0.9, 0.5, 0.45), 0.35, 0.1)
            spot(side * 0.045, -0.2, 0.05, 0.035, (0.25, 0.12, 0.1), 0.9, 0.4)
            spot(side * 0.07, -0.06, 0.06, 0.3, shade, 0.45, 0.1)
        }
        spot(0, -0.04, 0.06, 0.3, (0.97, 0.82, 0.7), 0.8, 0.1)
        spot(0, -0.15, 0.12, 0.1, (0.93, 0.74, 0.63), 0.8, 0.1)
        spot(0, -0.225, 0.18, 0.05, shade, 0.6, 0.1)
        // Mouth.
        spot(0, -0.31, 0.3, 0.075, (0.66, 0.3, 0.28), 1, 0.6)
        spot(0, -0.35, 0.24, 0.07, (0.76, 0.4, 0.37), 1, 0.5)
        spot(0, -0.325, 0.3, 0.018, (0.3, 0.1, 0.1), 0.9, 0.5)
        spot(0, -0.42, 0.26, 0.06, shade, 0.5, 0.1)
    }
}
