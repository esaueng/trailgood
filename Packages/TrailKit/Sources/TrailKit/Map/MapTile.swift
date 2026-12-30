import Foundation

/// What is on one square of the map, ready to be drawn. All points are in one list and take four bytes each.
public struct MapTile: Sendable {
    /// What something is. Only what the watch can show.
    public enum Kind: UInt8, Sendable, CaseIterable {
        // Land.
        case builtUp, park, field, wood, wetland, sand
        // Water.
        case water, river, stream
        // Ways.
        case path, track, service, minor, rail, major, highway
        // Places, as points.
        case state, city, town, village, hamlet, neighborhood, locality
        // More points.
        case lakeName, parkName, camp, peak, parking, ranger, toilet, tap

        /// Nil for one that this app doesn't know, which isn't shown.
        init?(_ text: String, in layer: Layer) {
            switch (layer, text) {
            case (.land, "town"): self = .builtUp
            case (.land, "park"): self = .park
            case (.land, "field"): self = .field
            case (.land, "wood"): self = .wood
            case (.land, "wetland"): self = .wetland
            case (.land, "sand"): self = .sand
            case (.water, "water"): self = .water
            case (.water, "river"): self = .river
            case (.water, "stream"): self = .stream
            case (.roads, "path"): self = .path
            case (.roads, "track"): self = .track
            case (.roads, "service"): self = .service
            case (.roads, "minor"): self = .minor
            case (.roads, "rail"): self = .rail
            case (.roads, "major"): self = .major
            case (.roads, "highway"): self = .highway
            case (.places, "state"): self = .state
            case (.places, "city"): self = .city
            case (.places, "town"): self = .town
            case (.places, "village"): self = .village
            case (.places, "hamlet"): self = .hamlet
            case (.places, "suburb"), (.places, "neighbourhood"), (.places, "quarter"): self = .neighborhood
            case (.places, "locality"): self = .locality
            case (.pois, "lake"): self = .lakeName
            case (.pois, "park"): self = .parkName
            case (.pois, "camp"): self = .camp
            case (.pois, "peak"): self = .peak
            case (.pois, "parking"): self = .parking
            case (.pois, "ranger"): self = .ranger
            case (.pois, "toilet"): self = .toilet
            case (.pois, "water_tap"): self = .tap
            default: return nil
            }
        }
    }

    enum Layer {
        case land, water, roads, places, pois

        init?(_ name: MapBytes) {
            if name.isText("land") {
                self = .land
            } else if name.isText("water") {
                self = .water
            } else if name.isText("roads") {
                self = .roads
            } else if name.isText("places") {
                self = .places
            } else if name.isText("pois") {
                self = .pois
            } else {
                return nil
            }
        }
    }

    public enum Shape: UInt8, Sendable { case points = 1, lines, areas }

    public struct Feature: Sendable {
        public var kind: Kind
        public var shape: Shape
        /// In `names`.
        public var name: Int32?
        /// How many live there, roughly. Nil where the map doesn't say.
        public var rank: UInt8?
        /// In `parts`.
        public var parts: Range<Int32>
    }

    /// A line, the edge of an area, or a point.
    public struct Part: Sendable {
        /// In `points`. An area ends where it begins.
        public var points: Range<Int32>
        /// Around all of them.
        public var least: SIMD2<Int16>
        public var most: SIMD2<Int16>
    }

    /// How far it is from one side to the other in the numbers of its points. They go on a little outside.
    public private(set) var extent: Int32
    public private(set) var features: [Feature] = []
    public private(set) var names: [String] = []
    public private(set) var parts: [Part] = []
    public private(set) var points: [SIMD2<Int16>] = []

    /// How much memory it takes, roughly.
    public var bytes: Int {
        points.capacity * MemoryLayout<SIMD2<Int16>>.stride + parts.capacity * MemoryLayout<Part>.stride
            + features.capacity * MemoryLayout<Feature>.stride + names.count * 48
    }

    // MARK: Limits

    /// Three to ten times as many as the fullest tile there is, which has 81,000 points in 5,600 parts. What goes past them isn't
    /// from us.
    enum Most {
        static let points = 300_000
        static let parts = 60_000
        static let features = 5000
        static let values = 5000
        static let layers = 32
        /// Bytes of a name.
        static let name = 120
    }

    // MARK: Reading

    /// Nil when anything about it is wrong: half a lake would be worse than the rougher map from farther out.
    public init?(_ data: Data) {
        guard let tile = data.withUnsafeBytes({ bytes in try? MapTile(reading: MapBytes(bytes)) }) else { return nil }
        self = tile
    }

    private init(reading bytes: MapBytes) throws(MapDamage) {
        var layers: [LayerParts] = []
        var bytes = bytes
        while !bytes.isAtEnd {
            let (id, kind) = try bytes.field()
            guard id == 3, kind == 2 else {
                try bytes.skip(kind)
                continue
            }
            layers.append(try LayerParts(try bytes.part()))
            guard layers.count <= Most.layers else { throw MapDamage() }
        }
        // They are drawn on each other, so they have one scale.
        extent = layers.first?.extent ?? 4096
        for layer in layers where layer.layer != nil {
            guard layer.extent == extent else { throw MapDamage() }
            try add(layer)
        }
        // They grow by doubling, and stay in memory.
        points = Array(points)
        parts = Array(parts)
    }

    /// A layer before anything in it is read. What a feature is stands behind all of them.
    private struct LayerParts {
        enum Value {
            case text(MapBytes)
            case number(UInt64)
            case other
        }
        /// What a feature says about itself, of what the watch wants to know.
        enum Key { case kind, name, rank, other }

        var layer: Layer?
        var extent: Int32 = 4096
        var features: [MapBytes] = []
        var keys: [Key] = []
        var values: [Value] = []

        init(_ layer: MapBytes) throws(MapDamage) {
            var bytes = layer
            while !bytes.isAtEnd {
                let (id, kind) = try bytes.field()
                switch (id, kind) {
                case (1, 2): self.layer = Layer(try bytes.part())
                case (2, 2):
                    features.append(try bytes.part())
                    guard features.count <= Most.features else { throw MapDamage() }
                case (3, 2):
                    let key = try bytes.part()
                    keys.append(key.isText("k") ? .kind : key.isText("n") ? .name : key.isText("r") ? .rank : .other)
                case (4, 2): values.append(try Self.value(try bytes.part()))
                case (5, 0):
                    let value = try bytes.number()
                    guard (256...8192).contains(value) else { throw MapDamage() }
                    extent = Int32(value)
                default: try bytes.skip(kind)
                }
                guard keys.count <= Most.values, values.count <= Most.values else { throw MapDamage() }
            }
        }

        private static func value(_ bytes: MapBytes) throws(MapDamage) -> Value {
            var (bytes, value) = (bytes, Value.other)
            while !bytes.isAtEnd {
                let (id, kind) = try bytes.field()
                switch (id, kind) {
                case (1, 2): value = .text(try bytes.part())
                case (4, 0), (5, 0): value = .number(try bytes.number())
                default: try bytes.skip(kind)
                }
            }
            return value
        }
    }

    private mutating func add(_ layer: LayerParts) throws(MapDamage) {
        guard let kindOf = layer.layer else { return }
        // Many features have the same name.
        var known: [Int: Int32] = [:]
        for var bytes in layer.features {
            var (kind, name, rank) = (Kind?.none, Int32?.none, UInt8?.none)
            var (shape, geometry) = (Shape?.none, MapBytes?.none)
            while !bytes.isAtEnd {
                let (id, type) = try bytes.field()
                switch (id, type) {
                case (2, 2):
                    var tags = try bytes.part()
                    while !tags.isAtEnd {
                        let (key, index) = (try tags.number(), try tags.number())
                        guard key < UInt64(layer.keys.count), index < UInt64(layer.values.count) else {
                            throw MapDamage()
                        }
                        switch (layer.keys[Int(key)], layer.values[Int(index)]) {
                        case (.kind, .text(let text)): kind = text.left <= 40 ? Kind(text.text, in: kindOf) : nil
                        case (.name, .text(let text)):
                            guard text.left > 0, text.left <= Most.name else { continue }
                            if known[Int(index)] == nil {
                                known[Int(index)] = Int32(names.count)
                                names.append(text.text)
                            }
                            name = known[Int(index)]
                        case (.rank, .number(let number)): rank = UInt8(clamping: number)
                        default: break
                        }
                    }
                case (3, 0): shape = UInt8(exactly: try bytes.number()).flatMap(Shape.init)
                case (4, 2): geometry = try bytes.part()
                default: try bytes.skip(type)
                }
            }
            guard let kind, let shape, let geometry else { continue }
            let first = Int32(parts.count)
            try add(geometry, shape)
            guard parts.count > Int(first) else { continue }
            features.append(
                Feature(kind: kind, shape: shape, name: name, rank: rank, parts: first..<Int32(parts.count)))
        }
    }

    /// Each number is how far it is from the last point. Those that go too far away end at the edge of what 16 bits can say, which is
    /// far outside.
    private mutating func add(_ bytes: MapBytes, _ shape: Shape) throws(MapDamage) {
        var bytes = bytes
        var (x, y): (Int32, Int32) = (0, 0)
        var first = points.count
        let fewest = shape == .points ? 1 : shape == .lines ? 2 : 4
        func step() throws(MapDamage) -> Int32 {
            let value = UInt32(truncatingIfNeeded: try bytes.number())
            return Int32(bitPattern: value >> 1) ^ (0 &- Int32(bitPattern: value & 1))
        }
        func end() throws(MapDamage) {
            if points.count - first >= fewest {
                var (least, most) = (points[first], points[first])
                for i in first..<points.count {
                    least = pointwiseMin(least, points[i])
                    most = pointwiseMax(most, points[i])
                }
                parts.append(Part(points: Int32(first)..<Int32(points.count), least: least, most: most))
                guard parts.count <= Most.parts else { throw MapDamage() }
            } else {
                points.removeLast(points.count - first)
            }
            first = points.count
        }
        while !bytes.isAtEnd {
            let command = try bytes.number()
            let count = command >> 3
            switch command & 7 {
            case 1, 2:
                // Each point takes two bytes at least.
                guard count > 0, count <= UInt64(bytes.left / 2) else { throw MapDamage() }
                guard points.count + Int(count) <= Most.points else { throw MapDamage() }
                let isStart = command & 7 == 1
                guard isStart || points.count > first, shape != .points || isStart else { throw MapDamage() }
                for _ in 0..<Int(count) {
                    if isStart { try end() }
                    (x, y) = (x &+ (try step()), y &+ (try step()))
                    points.append(SIMD2(Int16(clamping: x), Int16(clamping: y)))
                }
            case 7:
                guard shape == .areas, points.count > first, points.count < Most.points else { throw MapDamage() }
                points.append(points[first])
            default: throw MapDamage()
            }
        }
        try end()
    }
}
