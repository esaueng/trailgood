import CoreGraphics
import Observation
import SwiftUI
import TrailKit

/// Lines over the full map as one picture, a little larger than the screen. While the map moves the picture only moves with it.
/// A new one is made in the background when the map leaves it or has come much closer, and once the map rests, for just what is
/// on the screen then.
@MainActor @Observable
final class MapLayer {
    struct Picture {
        let image: CGImage
        let sketch: MapSketch
        /// What it was drawn for.
        let camera: MapCamera
        /// Of the screen then, points.
        let screen: CGSize

        /// Where it is on the screen.
        func frame(in now: MapCamera, _ size: CGSize) -> CGRect {
            let grown = now.world / camera.world
            let middle = now.point(camera.middle, in: size)
            let (width, height) = (
                (screen.width + 2 * MapLayer.margin) * grown, (screen.height + 2 * MapLayer.margin) * grown
            )
            return CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
        }
    }

    /// What the map shows now.
    struct Sight: Equatable {
        var camera: MapCamera
        var size: CGSize
        var isResting = true
        /// With the wrist down only what is news is drawn.
        var isSeen = false
    }

    /// So wide a strip around the screen is on the picture too, points. With it a picture has 1.7 MB on the largest watch.
    nonisolated static let margin = 48.0
    /// The next one is made when no more than this is left of the strip, points.
    private static let least = 14.0
    /// The same as for the pictures of the map: from then on what is there would be stretched too much.
    static let stretch = 0.75

    /// Nil also while nothing right can be shown. Then the map is there without it.
    private(set) var picture: Picture?
    @ObservationIgnored private(set) var sketch: MapSketch?
    /// Where there is nothing right to show, it is drawn before the next frame.
    @ObservationIgnored private let isNeededAtOnce: Bool
    @ObservationIgnored private var sight: Sight
    @ObservationIgnored private var studio: MapStudio
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ studio: MapStudio, _ sight: Sight, isNeededAtOnce: Bool) {
        (self.studio, self.sight, self.isNeededAtOnce) = (studio, sight, isNeededAtOnce)
    }

    /// Nothing of an older edition stays, not for a moment either: a closure could be missing on it.
    func use(_ studio: MapStudio) {
        self.studio = studio
        show(nil)
    }

    func show(_ new: MapSketch?) {
        guard new != sketch else { return }
        sketch = new
        guard let new else {
            stop()
            if picture != nil { picture = nil }
            return
        }
        if let picture, !picture.sketch.isRight(for: new) {
            stop()
            self.picture = nil
        }
        if isNeededAtOnce, picture == nil { drawAtOnce() }
        draw()
    }

    func look(_ new: Sight) {
        guard new != sight else { return }
        sight = new
        if let picture, isClosureOutside(picture) { drawAtOnce() }
        draw()
    }

    /// On the main thread, so only where the next frame would be wrong or empty without it.
    private func drawAtOnce() {
        guard let sketch else { return }
        stop()
        picture = studio.painter.picture(of: sketch, at: sight.camera, sight.size, margin: Self.margin).map {
            Picture(image: $0, sketch: sketch, camera: sight.camera, screen: sight.size)
        }
    }

    /// A finger can be faster than the next picture. Outside of the one there is the map has its own closures in red, but not one
    /// that only the hike knows.
    private func isClosureOutside(_ picture: Picture) -> Bool {
        guard let sketch, sketch.knowsMore else { return false }
        let frame = picture.frame(in: sight.camera, sight.size)
        guard !frame.contains(CGRect(origin: .zero, size: sight.size)) else { return false }
        return sketch.ground.closed.isThere(
            in: sketch.ground.view(in: sight.camera, sight.size), size: sight.size, outside: frame)
    }

    private func stop() {
        work?.cancel()
        work = nil
    }

    private var isMissing: Bool {
        guard let sketch else { return false }
        guard let picture, picture.screen == sight.size else { return true }
        if sight.isSeen, sight.isResting {
            // Just what is on the screen, as sharp as it can be.
            return picture.sketch != sketch || picture.camera != sight.camera
        }
        // While the map moves what is there is right, and is only drawn again when that can't be put off.
        if !sight.isSeen, sketch.isNews(after: picture.sketch) { return true }
        let closer = abs(picture.camera.zoom - sight.camera.zoom)
        let frame = picture.frame(in: sight.camera, sight.size)
        return closer > (sight.isResting ? 0.001 : Self.stretch)
            || min(-frame.minX, -frame.minY, frame.maxX - sight.size.width, frame.maxY - sight.size.height) < Self.least
    }

    private func draw() {
        guard work == nil, isMissing else { return }
        work = Task { [weak self] in
            while let self, isMissing, let sketch {
                let (sight, studio) = (sight, studio)
                let image = await studio.picture(of: sketch, at: sight.camera, sight.size)
                // Something else is made then, if anything.
                guard !Task.isCancelled else { return }
                // One that can't be made isn't asked for again before the map moves or shows something else.
                guard let image else { break }
                // What came meanwhile is drawn next. The map can also be elsewhere by now, where the one that is there has all that
                // is closed and this one doesn't.
                let new = Picture(image: image, sketch: sketch, camera: sight.camera, screen: sight.size)
                if let now = self.sketch, sketch.isRight(for: now), !isClosureOutside(new) { picture = new }
            }
            self?.work = nil
        }
    }
}

/// The picture of a layer. Moving it draws nothing.
struct MapLayerView: View {
    let engine: MapEngine
    let layer: MapLayer
    let size: CGSize
    let scale: Double

    var body: some View {
        // Never over the map of another edition.
        if let picture = layer.picture, picture.sketch.edition == engine.edition.number {
            let frame = picture.frame(in: engine.camera, size)
            Image(decorative: picture.image, scale: scale).resizable().interpolation(.low)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The hiker, who is at the right place at every moment.
struct HikerOnMap: View {
    let engine: MapEngine
    let me: DrawnMap.Me
    let size: CGSize

    var body: some View {
        Dot(me: me).equatable()
            .position(engine.camera.point(WorldPoint(me.place), in: size))
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Only drawn again when it looks different.
    private struct Dot: View, Equatable {
        let me: DrawnMap.Me

        var body: some View {
            Canvas { context, size in
                DrawnMap.draw(me, at: CGPoint(x: size.width / 2, y: size.height / 2), in: context)
            }
            .frame(width: 60, height: 60)
        }

        static nonisolated func == (a: Dot, b: Dot) -> Bool {
            a.me.facing == b.me.facing && a.me.isOld == b.me.isOld
        }
    }
}
