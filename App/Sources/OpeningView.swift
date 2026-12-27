import SwiftUI

/// The fold of the logo, as large as the screen, while the app loads. Drawn 390 by 844 points and made to fill.
struct OpeningView: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { space in
                let size = space.size
                let scale = max(size.width / 390, size.height / 844)
                Canvas { context, _ in
                    context.translateBy(x: (size.width - 390 * scale) / 2, y: (size.height - 844 * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    let screen = CGRect(x: -400, y: -400, width: 1200, height: 1700)
                    context.fill(
                        Path(screen),
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(uiColor: UIColor(hex: 0xFFEBCB)), Color(uiColor: UIColor(hex: 0xF0BE86)),
                            ]),
                            startPoint: CGPoint(x: 40, y: 0), endPoint: CGPoint(x: 200, y: 560)))
                    context.fill(
                        Self.lake,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(uiColor: UIColor(hex: 0x053038)), Color(uiColor: UIColor(hex: 0x0F6067)),
                            ]),
                            startPoint: CGPoint(x: 90, y: 120), endPoint: CGPoint(x: 380, y: 844)))
                }
            }
            .ignoresSafeArea()
            // As large as the logo, whatever the text size: it is a picture of the name.
            Text(verbatim: "TrailGood")
                .font(.custom("NationalPark-ExtraBold", fixedSize: 56)).foregroundStyle(.white)
                .minimumScaleFactor(0.5).lineLimit(1)
                .padding(.horizontal, 28).padding(.bottom, 20)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("TrailGood is opening the map")
    }

    private static let lake = Path { path in
        path.move(to: CGPoint(x: 430, y: -30))
        path.addCurve(
            to: CGPoint(x: 299.2, y: 111.4), control1: CGPoint(x: 390.6, y: 22.9), control2: CGPoint(x: 346.4, y: 69.2))
        path.addCurve(
            to: CGPoint(x: 6, y: 445.6), control1: CGPoint(x: 186.9, y: 211.8), control2: CGPoint(x: 71.1, y: 285.8))
        path.addCurve(
            to: CGPoint(x: -40, y: 610), control1: CGPoint(x: -15.3, y: 497.8), control2: CGPoint(x: -29.1, y: 553.5))
        path.addLine(to: CGPoint(x: -400, y: 1300))
        path.addLine(to: CGPoint(x: 800, y: 1300))
        path.addLine(to: CGPoint(x: 800, y: -400))
        path.closeSubpath()
    }
}

#Preview { OpeningView() }
