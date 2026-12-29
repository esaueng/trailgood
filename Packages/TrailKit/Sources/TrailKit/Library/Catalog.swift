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

    /// Only some hikes. All of a large region takes more memory for a moment than an app on a watch may have, so this looks
    /// for the text of those hikes and reads nothing else. It goes over the file once, however many they are.
    static func features(
        _ ids: Set<Hike.ID>, in data: Data
    ) throws -> (features: [HikeCollection.Feature], heights: [Hike.ID: String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var names: [Data: Hike.ID] = [:]
        for id in ids {
            // A slash can be written in two ways.
            names[try encoder.encode(id)] = id
            names[try JSONEncoder().encode(id)] = id
        }
        let lengths = Set(names.keys.map(\.count))
        return data.withUnsafeBytes { bytes in
            var (features, heights) = ([HikeCollection.Feature](), [Hike.ID: String]())
            var (depth, start, textStart) = (0, 0, 0)
            var (isInText, isEscaped) = (false, false)
            // The last text, and the name of the part of the file and of the heights that what follows belongs to.
            var text = 0..<0
            var part = 0..<0
            var key: Hike.ID?
            /// The hike whose id was seen in the object that is being read. It can be a text that only looks like one.
            var isWanted = false
            func name(_ range: Range<Int>) -> Hike.ID? {
                lengths.contains(range.count) ? names[Data(bytes[range])] : nil
            }
            let heightsName = Data(#""heights""#.utf8)
            for (i, byte) in bytes.enumerated() {
                if isInText {
                    if isEscaped {
                        isEscaped = false
                    } else if byte == UInt8(ascii: "\\") {
                        isEscaped = true
                    } else if byte == UInt8(ascii: "\"") {
                        isInText = false
                        text = textStart..<i + 1
                        if depth == 4, !isWanted { isWanted = name(text) != nil }
                        if depth == 2, let id = key {
                            heights[id] = try? JSONDecoder().decode(String.self, from: Data(bytes[text]))
                            key = nil
                        }
                    }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): (isInText, textStart) = (true, i)
                case UInt8(ascii: ":"):
                    if depth == 1 { part = text }
                    if depth == 2, Data(bytes[part]) == heightsName { key = name(text) }
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    key = nil
                    // The file itself is an object, with a list of them in it.
                    if depth == 3 { (start, isWanted) = (i, false) }
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    guard depth == 2, isWanted,
                        let feature = try? JSONDecoder().decode(
                            HikeCollection.Feature.self, from: Data(bytes[start...i])),
                        ids.contains(feature.hike.id)
                    else { continue }
                    features.append(feature)
                default: break
                }
            }
            return (features, heights)
        }
    }
}
