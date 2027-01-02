#if !os(watchOS)
    import CoreGraphics
    import Foundation
    import Vision

    /// Looks for what has to be blurred in a photo: Apple's Vision, or a stand-in for tests.
    public protocol PrivatePartsFinder: Sendable {
        /// Nil when it couldn't look. Then the hiker has to know that nobody has.
        func parts(of image: CGImage) async -> [PhotoBlur]?
    }

    /// Finds faces and what looks like a number plate, all on this iPhone. Of a face it only learns where it is: nothing that could tell
    /// whose it is is made, kept or compared. The letters of a plate are looked at once and kept nowhere. It misses some.
    public struct VisionFinder: PrivatePartsFinder {
        public init() {}

        @concurrent
        public func parts(of image: CGImage) async -> [PhotoBlur]? {
            guard let faces = Self.faces(in: image) else { return nil }
            // Without the plates it is still worth something, and the words on the screen never promise them.
            return (faces.map(Self.aroundFace) + Self.plates(in: image).map(Self.aroundPlate))
                .map { PhotoBlur($0, isFound: true) }
        }

        // MARK: Faces

        /// Vision looks at a small version of what it is given, so small faces are only found in a part of the picture.
        private static let halves = [
            CGRect(x: 0, y: 0, width: 0.6, height: 0.6), CGRect(x: 0.4, y: 0, width: 0.6, height: 0.6),
            CGRect(x: 0, y: 0.4, width: 0.6, height: 0.6), CGRect(x: 0.4, y: 0.4, width: 0.6, height: 0.6),
        ]

        private static func faces(in image: CGImage) -> [CGRect]? {
            guard var found = faces(in: image, part: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return nil }
            for half in halves {
                for face in faces(in: image, part: half) ?? []
                where !found.contains(where: { $0.contains(CGPoint(x: face.midX, y: face.midY)) }) {
                    found.append(face)
                }
            }
            return found
        }

        private static func faces(in image: CGImage, part: CGRect) -> [CGRect]? {
            guard let crop = crop(image, part) else { return nil }
            let request = VNDetectFaceRectanglesRequest()
            guard (try? VNImageRequestHandler(cgImage: crop).perform([request])) != nil else { return nil }
            return (request.results ?? []).map { whole(upright($0.boundingBox), of: part) }
        }

        /// Vision's box ends at the brows and the chin.
        static func aroundFace(_ face: CGRect) -> CGRect {
            CGRect(
                x: face.minX - face.width * 0.25, y: face.minY - face.height * 0.45, width: face.width * 1.5,
                height: face.height * 1.7)
        }

        // MARK: Number plates

        /// Vision knows no number plates. So: text that could be one, and where it could also be something else, only on a vehicle.
        private static func plates(in image: CGImage) -> [CGRect] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
            return (request.results ?? []).compactMap { line in
                guard let text = line.topCandidates(1).first?.string else { return nil }
                let box = upright(line.boundingBox)
                switch likeness(text) {
                case .plate: return box
                case .perhaps: return isOnVehicle(box, in: image) ? box : nil
                case .none: return nil
                }
            }
        }

        enum Likeness { case plate, perhaps, none }

        /// Whether these words could be on a number plate.
        static func likeness(_ text: String) -> Likeness {
            let letters = text.filter { !" -·•.:".contains($0) }
            guard (4...8).contains(letters.count), letters.contains(where: \.isNumber),
                letters.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isUppercase) })
            else { return .none }
            // As most of the states around here have them. A year or a height has no letters.
            if letters.wholeMatch(of: /[A-Z]{2,3}[0-9]{3,4}|[0-9][A-Z]{3}[0-9]{2,3}|[A-Z]{3}[0-9]{2}[A-Z]?/) != nil {
                return .plate
            }
            return .perhaps
        }

        private static func isOnVehicle(_ box: CGRect, in image: CGImage) -> Bool {
            let around = box.insetBy(dx: -box.width * 2.5, dy: -max(box.height * 6, box.width))
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let crop = crop(image, around) else { return false }
            let request = VNClassifyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: crop).perform([request])) != nil else { return false }
            return (request.results ?? []).contains { vehicles.contains($0.identifier) && $0.confidence > 0.2 }
        }

        /// As Vision calls them.
        static let vehicles: Set<String> = [
            "vehicle", "engine_vehicle", "automobile", "car", "truck", "semi_truck", "motorcycle", "motorhome", "van",
            "suv",
            "jeep", "sportscar", "police_car", "bus", "atv", "tractor", "boat", "speedboat", "license_plate",
        ]

        static func aroundPlate(_ text: CGRect) -> CGRect {
            text.insetBy(dx: -text.width * 0.15, dy: -text.height * 0.5)
        }

        // MARK: Boxes

        private static func crop(_ image: CGImage, _ part: CGRect) -> CGImage? {
            let (width, height) = (Double(image.width), Double(image.height))
            return image.cropping(
                to: CGRect(
                    x: part.minX * width, y: part.minY * height, width: part.width * width,
                    height: part.height * height
                ).integral)
        }

        /// Vision counts from the bottom.
        private static func upright(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }

        private static func whole(_ box: CGRect, of part: CGRect) -> CGRect {
            CGRect(
                x: part.minX + box.minX * part.width, y: part.minY + box.minY * part.height,
                width: box.width * part.width, height: box.height * part.height)
        }
    }
#endif
