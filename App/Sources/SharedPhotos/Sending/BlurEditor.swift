import SwiftUI
import TrailKit

/// The photo as large as the screen, to blur more of it or less. A tap adds a blur or takes one away, and two fingers look closer.
struct BlurEditor: View {
    let photos: PhotosToSend
    let id: HikePhoto.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var picture: UIImage?

    var body: some View {
        let draft = photos[id]
        VStack(spacing: 0) {
            // With the largest text the long sentence would leave no room for the photo.
            Text(
                textSize.isAccessibilitySize
                    ? "Tap to blur, or to take a blur away."
                    : "Tap a face, a number plate or anything private to blur it. Tap a blur to take it away."
            )
            .foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            BlurPicture(picture: picture, blurs: draft?.blurs ?? []) { photos.set($0, of: id) }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.mist).clipped()
            Dock { Button("Done") { dismiss() }.buttonStyle(.main) }
        }
        .background(.paper)
        .task(id: draft?.ready) {
            guard let data = draft?.ready?.picture else { return }
            let new = await Self.read(data)
            if !Task.isCancelled { picture = new }
        }
        .onChange(of: model.session?.id) { if model.session != nil { dismiss() } }
    }

    @concurrent
    private static func read(_ data: Data) async -> UIImage? { UIImage(data: data)?.preparingForDisplay() }
}

/// UIKit's, as SwiftUI can't look closer at a place.
private struct BlurPicture: UIViewRepresentable {
    let picture: UIImage?
    let blurs: [PhotoBlur]
    let change: ([PhotoBlur]) -> Void

    func makeUIView(context: Context) -> BlurScroll { BlurScroll() }

    func updateUIView(_ view: BlurScroll, context: Context) {
        view.change = change
        view.show(picture, blurs)
    }
}

final class BlurScroll: UIScrollView, UIScrollViewDelegate {
    var change: ([PhotoBlur]) -> Void = { _ in }
    private let image = UIImageView()
    private var blurs: [PhotoBlur] = []
    private var frames: [PhotoBlur.ID: Edge] = [:]
    /// The one of the last layout. Turning the iPhone is another one.
    private var room = CGSize.zero
    /// How large a new blur is on the screen, whatever the hiker looks at, points.
    private static let size = 56.0

    init() {
        super.init(frame: .zero)
        (delegate, maximumZoomScale) = (self, 8)
        (showsHorizontalScrollIndicator, showsVerticalScrollIndicator) = (false, false)
        contentInsetAdjustmentBehavior = .never
        image.isUserInteractionEnabled = true
        addSubview(image)
        image.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ picture: UIImage?, _ blurs: [PhotoBlur]) {
        let isOther = image.image?.size != picture?.size
        (image.image, self.blurs) = (picture, blurs)
        if isOther { room = .zero }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = image.image?.size, size.width > 0, bounds.width > 0, bounds.height > 0 else { return }
        if room != bounds.size {
            room = bounds.size
            zoomScale = 1
            let scale = min(room.width / size.width, room.height / size.height)
            image.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            contentSize = image.frame.size
        }
        putInTheMiddle()
        putFrames()
    }

    private func putInTheMiddle() {
        let (x, y) = (
            max((bounds.width - image.frame.width) / 2, 0), max((bounds.height - image.frame.height) / 2, 0)
        )
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    /// Around each blur, always as wide on the screen.
    private func putFrames() {
        for (id, edge) in frames where !blurs.contains(where: { $0.id == id }) {
            edge.removeFromSuperview()
            frames[id] = nil
        }
        for (index, blur) in blurs.enumerated() {
            let edge = frames[blur.id] ?? Edge()
            if edge.superview == nil { image.addSubview(edge) }
            frames[blur.id] = edge
            edge.frame = CGRect(
                x: blur.box.minX * image.bounds.width, y: blur.box.minY * image.bounds.height,
                width: blur.box.width * image.bounds.width, height: blur.box.height * image.bounds.height)
            edge.draw(at: zoomScale)
            edge.accessibilityLabel =
                "Blur \(index + 1) of \(blurs.count), \(Self.name(of: CGPoint(x: blur.box.midX, y: blur.box.midY)))"
            edge.remove = { [weak self] in self?.remove(blur.id) }
        }
        accessibilityElements = [whole] + blurs.compactMap { frames[$0.id] }
        whole.accessibilityFrameInContainerSpace = image.frame
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        putInTheMiddle()
        putFrames()
    }

    // MARK: Changing them

    @objc private func tap(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: image)
        let (wide, high) = (image.bounds.width, image.bounds.height)
        guard wide > 0, high > 0 else { return }
        if let index = PhotoBlur.index(at: CGPoint(x: point.x / wide, y: point.y / high), in: blurs) {
            return remove(blurs[index].id)
        }
        let size = Self.size / zoomScale
        add(
            CGRect(
                x: (point.x - size / 2) / wide, y: (point.y - size / 2) / high, width: size / wide,
                height: size / high))
    }

    private func add(_ box: CGRect) { set(blurs + [PhotoBlur(box)]) }
    private func remove(_ id: PhotoBlur.ID) { set(blurs.filter { $0.id != id }) }

    private func set(_ new: [PhotoBlur]) {
        blurs = new
        change(new)
        // The frame is there at once, and the blur in a moment.
        setNeedsLayout()
    }

    // MARK: VoiceOver

    /// The picture itself. Nobody who can't see it can tap a face, but they can blur a part of it.
    private lazy var whole: UIAccessibilityElement = {
        let element = UIAccessibilityElement(accessibilityContainer: self)
        element.accessibilityLabel = "The photo as others get it"
        element.accessibilityTraits = .image
        element.accessibilityHint = "Actions blur a part of it"
        element.accessibilityIdentifier = "photo-to-blur"
        element.accessibilityCustomActions = (0..<9).map { part in
            let (x, y) = (Double(part % 3) / 3, Double(part / 3) / 3)
            let name = Self.name(of: CGPoint(x: x + 1.0 / 6, y: y + 1.0 / 6))
            return UIAccessibilityCustomAction(name: "Blur \(name)") { [weak self] _ in
                self?.add(CGRect(x: x, y: y, width: 1.0 / 3, height: 1.0 / 3))
                return self != nil
            }
        }
        return element
    }()

    private static func name(of point: CGPoint) -> String {
        let (column, row) = (min(Int(point.x * 3), 2), min(Int(point.y * 3), 2))
        return [
            ["upper left", "top", "upper right"], ["left", "middle", "right"], ["lower left", "bottom", "lower right"],
        ][row][column]
    }

    private final class Edge: UIView {
        var remove: () -> Void = {}
        private let (outer, inner) = (CAShapeLayer(), CAShapeLayer())

        init() {
            super.init(frame: .zero)
            // The tap is for the picture under it, which knows which blur is on top.
            isUserInteractionEnabled = false
            for (line, color) in [(outer, UIColor.black.withAlphaComponent(0.6)), (inner, UIColor.white)] {
                (line.fillColor, line.strokeColor) = (nil, color.cgColor)
                layer.addSublayer(line)
            }
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityHint = "Takes it away"
            accessibilityIdentifier = "blur"
        }

        required init?(coder: NSCoder) { nil }

        func draw(at zoom: Double) {
            let path = UIBezierPath(roundedRect: bounds, cornerRadius: 6 / zoom).cgPath
            (outer.path, inner.path) = (path, path)
            (outer.lineWidth, inner.lineWidth) = (4 / zoom, 2 / zoom)
        }

        override func accessibilityActivate() -> Bool {
            remove()
            return true
        }
    }
}
