import MapLibre
import UIKit

/// Tells when it has a new size. MapLibre knows it only once the view is laid out, which can be after the last update
/// by SwiftUI, and fitted before that a map shows far too much.
final class SizedMapView: MLNMapView {
    var onResize: ((SizedMapView) -> Void)?
    private(set) var laidOutSize = CGSize.zero
    /// The screen around it tells what is on it, and has a compass and a credit of its own.
    var isSilent = false

    override func accessibilityElementCount() -> Int { isSilent ? 0 : super.accessibilityElementCount() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        onResize?(self)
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
