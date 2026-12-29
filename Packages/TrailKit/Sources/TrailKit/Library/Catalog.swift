import Foundation

/// `catalog-*.json`: every hike of the state, without its closures.
struct Catalog: Decodable {
    var hikes: [Entry]

    struct Entry: Decodable {
        var id: String
        var region: String
        var name: String
        var place: String
        var shape: String
        var trail_miles: Double
        var walk_miles: Double?
        var circuit_miles: Double?
        var ends_apart_m: Double?
        var climb_ft: Double?
        var climb_back_ft: Double?
        var surface: String?
        var confidence: String
        var may_be_private: String?
        var point: [Double]
        var line: OutlineLine

        var hike: Hike {
            Hike(
                id: id, name: name, place: place, shape: Hike.Shape(rawValue: shape) ?? .network,
                trailMiles: trail_miles, walkMiles: walk_miles, endsApart: ends_apart_m, circuitMiles: circuit_miles,
                climbFeet: climb_ft, climbBackFeet: climb_back_ft, surface: surface, access: .unknown, parking: [],
                sources: [],
                confidence: Hike.Confidence(rawValue: confidence) ?? .needsReview, issues: [], lines: line.lines,
                mayBePrivate: may_be_private, region: region, isOutline: true,
                mark: point.count >= 2 ? Coordinate(latitude: point[1], longitude: point[0]) : nil)
        }
    }
}

/// The rough line of a hike in the catalog, within about 10 m of its trails. Its parts have no order and no direction. The
/// only place that knows how it is written: a text for each part, in Google's Encoded Polyline format with five decimals,
/// latitude first.
struct OutlineLine: Decodable {
    var lines: [[Coordinate]]

    init(from decoder: Decoder) throws {
        let values = try decoder.singleValueContainer()
        lines = try values.decode([String].self).map { text in
            guard let line = Self.line(text) else {
                throw DecodingError.dataCorruptedError(in: values, debugDescription: "Not a line")
            }
            return line
        }.filter { $0.count >= 2 }
    }

    static func line(_ text: String) -> [Coordinate]? {
        var line: [Coordinate] = []
        var (latitude, longitude) = (0, 0)
        var (value, shift, isLongitude) = (0, 0, false)
        for byte in text.utf8 {
            let bits = Int(byte) - 63
            guard (0..<64).contains(bits), shift <= 30 else { return nil }
            value |= (bits & 0x1F) << shift
            shift += 5
            guard bits < 0x20 else { continue }
            let step = value & 1 == 1 ? ~(value >> 1) : value >> 1
            (value, shift) = (0, 0)
            if isLongitude {
                longitude += step
                guard abs(latitude) <= 90_00000, abs(longitude) <= 180_00000 else { return nil }
                line.append(Coordinate(latitude: Double(latitude) / 1e5, longitude: Double(longitude) / 1e5))
            } else {
                latitude += step
            }
            isLongitude.toggle()
        }
        return shift == 0 && !isLongitude ? line : nil
    }
}

/// `closures-*.json`: what is known about the closures of every hike.
struct ClosureList: Decodable {
    /// When each source was last read.
    var read: [String: String]
    var hikes: [Hike.ID: Entry]

    struct Entry: Decodable {
        struct Section: Decodable {
            var kind: String
            var lines: [[[Double]]]
        }
        var access: HikeCollection.Feature.Properties.Access
        var sections: [Section]
    }

    /// `hike` with its closures. One that isn't in the list has unknown ones: nobody may read that as "none listed".
    func applied(to hike: Hike) -> Hike {
        var hike = hike
        let entry = hikes[hike.id]
        hike.access = entry?.access.value ?? .unknown
        hike.sections = (entry?.sections ?? []).map {
            Hike.Section(
                kind: Hike.Section.Kind(rawValue: $0.kind) ?? .closed,
                lines: LineGeometry(coordinates: $0.lines).lines)
        }
        return hike
    }
}

/// `trails-<region>-*.json`: every hike of a region in full, without its closures.
struct RegionTrails: Decodable {
    var features: [HikeCollection.Feature]
    /// By hike, as `TrailHeights` reads them. Files from before 2027 have none.
    var heights: [Hike.ID: String]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        features = try values.decode([HikeCollection.Feature].self, forKey: .features)
        // The trails are good without them.
        heights = (try? values.decodeIfPresent([Hike.ID: String].self, forKey: .heights)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case features, heights }

    /// In full, still without closures.
    var hikes: [Hike] {
        features.map { feature in
            var hike = feature.hike
            hike.heights = heights[hike.id].map { TrailHeights(lines: hike.lines, text: $0) }
            return hike
        }
    }

    /// Only these hikes, still without closures. All of a large region takes more memory for a moment than an app on a watch
    /// may have, so this looks at the `id` in the `properties` of each and reads only those that are wanted. Those that
    /// aren't in it are left out. Of two with the same id it is the first. They come in the order of the file, as on the phone.
    /// - Parameter withHeights: Then it goes on to the end of the file for them.
    static func hikes(_ ids: Set<Hike.ID>, in data: Data, withHeights: Bool = false) -> [Hike] {
        data.withUnsafeBytes { bytes in
            var (hikes, found) = ([Hike](), Set<Hike.ID>())
            var heights: [Hike.ID: String] = [:]
            var (depth, start) = (0, 0)
            // The last text, with its quotes.
            var (text, textHasEscape) = (0...0, false)
            var (isInText, isEscaped) = (false, false)
            // What comes is the value of these, and the hike is a wanted one.
            var (isProperties, isID, isWanted) = (false, false, false)
            // The same for the part with the heights, and the wanted hike that those in it are of.
            var (isHeights, heightsOf) = (false, nil as Hike.ID?)
            func lastText() -> String? {
                textHasEscape
                    ? try? JSONDecoder().decode(String.self, from: Data(bytes[text]))
                    : String(decoding: bytes[text].dropFirst().dropLast(), as: UTF8.self)
            }
            for (i, byte) in bytes.enumerated() {
                if isInText {
                    if isEscaped {
                        isEscaped = false
                    } else if byte == UInt8(ascii: "\\") {
                        (isEscaped, textHasEscape) = (true, true)
                    } else if byte == UInt8(ascii: "\"") {
                        (isInText, text) = (false, text.lowerBound...i)
                        if depth == 4, isID, let id = lastText() { isWanted = ids.contains(id) && !found.contains(id) }
                        if depth == 2, let id = heightsOf { (heights[id], heightsOf) = (lastText(), nil) }
                    }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): (isInText, text, textHasEscape) = (true, i...i, false)
                case UInt8(ascii: ":"):
                    if depth == 1 { isHeights = withHeights && lastText() == "heights" }
                    if depth == 2, isHeights { heightsOf = lastText().flatMap { ids.contains($0) ? $0 : nil } }
                    if depth == 3 { isProperties = lastText() == "properties" }
                    if depth == 4 { isID = isProperties && lastText() == "id" }
                case UInt8(ascii: ","):
                    if depth == 3 { isProperties = false }
                    if depth == 4 { isID = false }
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    heightsOf = nil
                    // The file itself is an object, with a list of them in it.
                    if depth == 3 { (start, isProperties, isWanted) = (i, false, false) }
                    if depth == 4 { isID = false }
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    guard depth == 2, isWanted else { continue }
                    let hike = autoreleasepool {
                        try? JSONDecoder().decode(HikeCollection.Feature.self, from: Data(bytes[start...i])).hike
                    }
                    guard let hike, ids.contains(hike.id), found.insert(hike.id).inserted else { continue }
                    hikes.append(hike)
                    if found.count == ids.count, !withHeights { return hikes }
                default: break
                }
            }
            for i in hikes.indices {
                hikes[i].heights = heights[hikes[i].id].map { TrailHeights(lines: hikes[i].lines, text: $0) }
            }
            return hikes
        }
    }
}
