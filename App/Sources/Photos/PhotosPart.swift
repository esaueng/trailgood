import MapLibre
import TrailKit
import UIKit

extension MapScene {
    /// The hiker's own photos where they were taken.
    struct Photos: Equatable {
        var hike: HikeRecording.ID
        /// In the order of the walk. Those without a place aren't on the map.
        var photos: [HikePhoto]
        /// Where the pictures are.
        var files: [HikePhoto.ID: URL]
    }
}

/// Small round pictures. Where they would cover each other there is one for all of them, with how many they are.
final class PhotosPart: MapPart {
    /// Across, with the edge, points.
    nonisolated static let size = 40.0
    /// From one middle to the next at least, points.
    nonisolated static let apart = 50.0

    private var style: MLNStyle?
    private var source: MLNShapeSource?
    private var isDark = false
    private var scene: MapScene.Photos?
    private(set) var groups: [PhotoGroup] = []
    /// How many meters a point was when the groups were made.
    private var metres: Double?
    private var loading: Task<Void, Never>?
    /// What was given to the style, and whether its picture is in it yet.
    private var images: [String: Bool] = [:]

    func add(to style: MapLayers) {
        let source = style.source("photos")
        let layer = MapLook.symbols("photos", source, image: "")
        layer.iconImageName = NSExpression(forKeyPath: "image")
        // Always there, and the names go out of their way.
        layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
        style.add(layer)
        (self.style, self.source, isDark, images) = (style.style, source, style.isDark, [:])
        show()
    }

    func styleGoes() {
        loading?.cancel()
        (style, source) = (nil, nil)
    }

    func draw(_ scene: MapScene) {
        guard self.scene != scene.photos else { return }
        self.scene = scene.photos
        group()
    }

    /// - Parameter metres: How many a point is now. The groups only change in steps, so that nothing flickers under two fingers.
    func see(metres: Double) {
        guard metres > 0 else { return }
        // The farthest of each half level, so that they are far enough apart in all of it.
        let step = exp2((log2(metres) * 2).rounded(.up) / 2)
        guard step != self.metres else { return }
        self.metres = step
        group()
    }

    /// The first photo of the group at a place.
    func photo(at place: Coordinate, within reach: Double) -> HikePhoto.ID? {
        groups.map { ($0, $0.place.distance(to: place)) }.filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0.photos.first
    }

    private func group() {
        let new = metres.flatMap { metres in scene.map { PhotoGroup.all($0.photos, apart: Self.apart * metres) } } ?? []
        guard new != groups else { return }
        groups = new
        show()
    }

    private func name(_ group: PhotoGroup) -> String {
        "photo-\(group.photos.first?.uuidString ?? "")-\(group.photos.count)"
    }

    private func show() {
        loading?.cancel()
        guard let style, let source else { return }
        let (now, groups) = (Set(groups.map(name)), groups)
        for group in groups where images[name(group)] != true {
            // Its place is there at once, and its picture a moment later.
            let known = group.photos.first.flatMap { scene?.files[$0] }.flatMap(PhotoPictures.shared.known)
            if known != nil || images[name(group)] == nil { put(known, on: group, in: style) }
        }
        source.shape = MLNShapeCollectionFeature(
            shapes: groups.map { group in
                let point = MLNPointFeature()
                point.coordinate = group.place.location
                point.attributes = ["image": name(group)]
                return point
            })
        for old in images.keys where !now.contains(old) {
            style.removeImage(forName: old)
            images[old] = nil
        }
        loading = Task { [weak self] in
            for group in groups {
                guard let self, let file = group.photos.first.flatMap({ self.scene?.files[$0] }) else { return }
                if images[name(group)] == true { continue }
                guard let picture = await PhotoPictures.shared.small(file) else { continue }
                // Nothing may be put on a map whose style is gone.
                guard !Task.isCancelled, let style = self.style else { return }
                put(picture, on: group, in: style)
            }
        }
    }

    private func put(_ picture: UIImage?, on group: PhotoGroup, in style: MLNStyle) {
        style.setImage(MapLook.photo(picture, count: group.photos.count, dark: isDark), forName: name(group))
        images[name(group)] = picture != nil
    }
}

extension MapLook {
    /// Round, with the edge that everything on the map has, and with how many there are in the corner.
    static func photo(_ picture: UIImage?, count: Int, dark: Bool) -> UIImage {
        // Room for the number, and its middle is still the middle of the picture.
        let box = CGRect(x: 0, y: 0, width: PhotosPart.size + 12, height: PhotosPart.size + 12)
        return UIGraphicsImageRenderer(size: box.size).image { context in
            let circle = box.insetBy(dx: 6, dy: 6)
            edge.side(dark: dark).setFill()
            UIBezierPath(ovalIn: circle).fill()
            let inner = circle.insetBy(dx: 2.5, dy: 2.5)
            context.cgContext.saveGState()
            UIBezierPath(ovalIn: inner).addClip()
            UIColor.mist.side(dark: dark).setFill()
            UIRectFill(inner)
            if let picture, picture.size.width > 0, picture.size.height > 0 {
                let scale = max(inner.width / picture.size.width, inner.height / picture.size.height)
                let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
                picture.draw(
                    in: CGRect(
                        x: inner.midX - size.width / 2, y: inner.midY - size.height / 2, width: size.width,
                        height: size.height))
            }
            context.cgContext.restoreGState()
            guard count > 1 else { return }
            let words = NSAttributedString(
                string: "\(count)",
                attributes: [
                    .font: UIFont(name: "NationalPark-Bold", size: 13) ?? .boldSystemFont(ofSize: 13),
                    .foregroundColor: UIColor.onLake.side(dark: dark),
                ])
            let size = words.size()
            let width = max(ceil(size.width) + 8, 20)
            let sign = CGRect(x: box.maxX - width, y: 0, width: width, height: 20)
            edge.side(dark: dark).setFill()
            UIBezierPath(roundedRect: sign, cornerRadius: 10).fill()
            UIColor.lake.side(dark: dark).setFill()
            UIBezierPath(roundedRect: sign.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 8.5).fill()
            words.draw(at: CGPoint(x: sign.midX - size.width / 2, y: sign.midY - size.height / 2))
        }
    }
}
