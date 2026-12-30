import MapLibre
import UIKit

/// Tells when it has a new size. MapLibre knows it only once the view is laid out, which can be after the last update
/// by SwiftUI, and fitted before that a map shows far too much. And it doesn't turn by accident (`Twist`).
final class SizedMapView: MLNMapView {
    var onResize: ((SizedMapView) -> Void)?
    private(set) var laidOutSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        onResize?(self)
    }

    private var twist = Twist()

    /// In front of MapLibre's own, which adds up every tremble of the fingers and turns from 3° on, or at once when they
    /// turned before they moved apart. It is told of nothing until then: a turn that it may not make at the end of a gesture
    /// would never end for it.
    @objc(handleRotateGesture:) private func turn(with fingers: UIRotationGestureRecognizer) {
        if fingers.state == .began { twist = Twist() }
        if !twist.isMeant {
            twist.add(fingers.rotation * 180 / .pi)
            // Else the map would catch up with them in one go.
            fingers.rotation = 0
        }
        let name = #selector(turn(with:))
        guard twist.isMeant, let turn = class_getInstanceMethod(MLNMapView.self, name) else { return }
        typealias Turn = @convention(c) (MLNMapView, Selector, UIRotationGestureRecognizer) -> Void
        unsafeBitCast(method_getImplementation(turn), to: Turn.self)(self, name, fingers)
    }
}

extension MLNMapView {
    /// The same for every map in the app. Whose map it is stands on each screen (`MapCredit`).
    func setUp() {
        logoView.isHidden = true
        attributionButton.isHidden = true
        compassViewPosition = .topRight
        minimumZoomLevel = 6
        maximumZoomLevel = 18
        automaticallyAdjustsContentInset = false
    }
}
