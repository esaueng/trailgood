#if !os(watchOS)
    import CoreGraphics
    import Foundation

    /// A part of a photo that others don't get to see. Only where it is, and nothing about what was there.
    public struct PhotoBlur: Sendable, Hashable, Identifiable {
        public let id: UUID
        /// As shares of the picture, from its upper left corner.
        public var box: CGRect
        /// The app found it, and the hiker didn't add it.
        public var isFound: Bool

        /// What lies beside the picture is left out.
        public init(_ box: CGRect, isFound: Bool = false) {
            (id, self.isFound) = (UUID(), isFound)
            let inside = box.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            self.box = inside.isNull ? .zero : inside
        }

        /// The last one that was added is on top.
        public static func index(at point: CGPoint, in blurs: [PhotoBlur]) -> Int? {
            blurs.lastIndex { $0.box.contains(point) }
        }
    }

    /// The pixels of a picture, to take parts of it away for good.
    struct Pixels {
        /// Red, green, blue, and one that isn't used.
        private(set) var bytes: [UInt8]
        let width, height: Int

        /// The longer side is never longer than this, pixels. A smaller one doesn't grow.
        init?(_ image: CGImage, longest: Int) {
            guard image.width > 0, image.height > 0 else { return nil }
            let scale = min(Double(longest) / Double(max(image.width, image.height)), 1)
            (width, height) = (
                max(Int((Double(image.width) * scale).rounded()), 1),
                max(Int((Double(image.height) * scale).rounded()), 1)
            )
            bytes = [UInt8](repeating: 255, count: width * height * 4)
            let isDrawn = bytes.withUnsafeMutableBytes { [width, height] in
                guard let context = Self.context($0.baseAddress, width, height) else { return false }
                let all = CGRect(x: 0, y: 0, width: width, height: height)
                // Under what can be seen through.
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(all)
                context.interpolationQuality = .high
                context.draw(image, in: all)
                return true
            }
            if !isDrawn { return nil }
        }

        var image: CGImage? {
            var copy = bytes
            return copy.withUnsafeMutableBytes { Self.context($0.baseAddress, width, height)?.makeImage() }
        }

        private static func context(_ data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int) -> CGContext? {
            CGColorSpace(name: CGColorSpace.sRGB).flatMap {
                CGContext(
                    data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: $0,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            }
        }

        /// A blurred part is drawn from at most this many colors across, and as many down.
        static let mostAcross = 4
        /// Each of them stands for at least this many pixels across.
        static let leastPixels = 12
        /// And is rounded to a multiple of this, of 255.
        static let steps = 16

        /// Takes what is in the box away. From all of it only a few mean colors are left, and the new part is drawn from those alone:
        /// whoever has the picture has no more than them, so nothing can bring back what was there.
        mutating func blur(_ box: CGRect) {
            let left = max(Int((box.minX * Double(width)).rounded(.down)), 0)
            let top = max(Int((box.minY * Double(height)).rounded(.down)), 0)
            let right = min(Int((box.maxX * Double(width)).rounded(.up)), width)
            let bottom = min(Int((box.maxY * Double(height)).rounded(.up)), height)
            guard right > left, bottom > top else { return }
            let columns = Self.parts(right - left), rows = Self.parts(bottom - top)
            var colors = [Double](repeating: 0, count: columns * rows * 3)
            for row in 0..<rows {
                let ys = top + row * (bottom - top) / rows..<top + (row + 1) * (bottom - top) / rows
                for column in 0..<columns {
                    let xs = left + column * (right - left) / columns..<left + (column + 1) * (right - left) / columns
                    var sums = (0, 0, 0)
                    for y in ys {
                        for x in xs {
                            let at = (y * width + x) * 4
                            sums = (sums.0 + Int(bytes[at]), sums.1 + Int(bytes[at + 1]), sums.2 + Int(bytes[at + 2]))
                        }
                    }
                    let (at, count) = ((row * columns + column) * 3, Double(ys.count * xs.count * Self.steps))
                    for (part, sum) in [sums.0, sums.1, sums.2].enumerated() {
                        colors[at + part] = min((Double(sum) / count).rounded() * Double(Self.steps), 255)
                    }
                }
            }
            // From the middle of one color to the middle of the next.
            func place(_ pixel: Int, _ length: Int, _ count: Int) -> (from: Int, to: Int, share: Double) {
                let at = min(max((Double(pixel) + 0.5) / Double(length) * Double(count) - 0.5, 0), Double(count - 1))
                let from = Int(at)
                return (from, min(from + 1, count - 1), at - Double(from))
            }
            let across = (0..<right - left).map { place($0, right - left, columns) }
            for y in top..<bottom {
                let down = place(y - top, bottom - top, rows)
                for x in left..<right {
                    let side = across[x - left]
                    for part in 0..<3 {
                        func color(_ row: Int) -> Double {
                            let (a, b) = (
                                colors[(row * columns + side.from) * 3 + part],
                                colors[(row * columns + side.to) * 3 + part]
                            )
                            return a + (b - a) * side.share
                        }
                        let (above, below) = (color(down.from), color(down.to))
                        bytes[(y * width + x) * 4 + part] = UInt8(above + (below - above) * down.share)
                    }
                }
            }
        }

        private static func parts(_ pixels: Int) -> Int { min(max(pixels / leastPixels, 1), mostAcross) }
    }
#endif
