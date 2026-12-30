import CryptoKit
import Foundation
import WaterKit

/// All that another device needs to follow a hike just as this one does: the trail or route with its closures and heights as they
/// were when it began, and the recording as it was then. So the other device needs neither the same trails nor the same edition.
/// It stays beside the fixes for as long as the hike goes on.
public struct HandedHike: Sendable, Codable {
    public var hike: Hike
    public var recording: HikeRecording

    public init(_ hike: Hike, _ recording: HikeRecording) { (self.hike, self.recording) = (hike, recording) }

    private enum CodingKeys: String, CodingKey { case hike, recording, lines, sections, own, route, heights, land }

    private struct Heights: Codable {
        /// Nil when they are those of the hike.
        var lines: PackedLines?
        var text: String?
    }
    private struct Land: Codable { var trails, others: PackedLines }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        recording = try values.decode(HikeRecording.self, forKey: .recording)
        var hike = try values.decode(Hike.self, forKey: .hike)
        hike.lines = try values.decode(PackedLines.self, forKey: .lines).lines
        let sections = try values.decode([PackedLines].self, forKey: .sections)
        // Rather no hike than one with a closure missing.
        guard sections.count == hike.sections.count else {
            throw DecodingError.dataCorruptedError(forKey: .sections, in: values, debugDescription: "Not all closures")
        }
        for (i, section) in sections.enumerated() { hike.sections[i].lines = section.lines }
        hike.ownStretches = try values.decode(PackedLines.self, forKey: .own).lines
        if let line = try values.decodeIfPresent(PackedLines.self, forKey: .route)?.lines.first {
            hike.route?.line = line
        }
        if let land = try values.decodeIfPresent(Land.self, forKey: .land) {
            hike.privateLand = PrivateLand(land.trails.lines, others: land.others.lines)
        }
        if let parts = try values.decodeIfPresent([Heights].self, forKey: .heights) {
            hike.heights = TrailHeights(pieces: parts.map { ($0.lines?.lines, $0.text) }, on: hike)
        }
        self.hike = hike
        recording.take(route: hike.route)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        var (rest, recording) = (hike, recording)
        rest.lines = []
        rest.ownStretches = []
        rest.route?.line = []
        for i in rest.sections.indices { rest.sections[i].lines = [] }
        recording.take(route: nil)
        try values.encode(rest, forKey: .hike)
        try values.encode(recording, forKey: .recording)
        try values.encode(PackedLines(hike.lines), forKey: .lines)
        try values.encode(hike.sections.map { PackedLines($0.lines) }, forKey: .sections)
        try values.encode(PackedLines(hike.ownStretches), forKey: .own)
        try values.encodeIfPresent(hike.route.map { PackedLines([$0.line]) }, forKey: .route)
        try values.encodeIfPresent(
            hike.privateLand.map { Land(trails: PackedLines($0.parts.trails), others: PackedLines($0.parts.others)) },
            forKey: .land)
        try values.encodeIfPresent(
            hike.heights?.pieces(on: hike).map { Heights(lines: $0.lines.map(PackedLines.init), text: $0.text) },
            forKey: .heights)
    }
}

/// Lines in a small and exact form. The heights and the graph need every place to be the very same.
struct PackedLines: Sendable, Hashable, Codable {
    var lines: [[Coordinate]]

    init(_ lines: [[Coordinate]]) { self.lines = lines }

    /// The data has five to seven digits after the point. Lines that the hiker has walked have more, and stay as they are.
    private static let step = 1e7

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let data = try container.decode(Data.self)
        guard let lines = Self.unpack(data) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "No lines")
        }
        self.lines = lines
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.pack(lines))
    }

    static func pack(_ lines: [[Coordinate]]) -> Data {
        let numbers = lines.joined().flatMap { [$0.latitude, $0.longitude] }
        let isShort = numbers.allSatisfy { abs($0) <= 360 && ($0 * step).rounded() / step == $0 }
        var data = Data([isShort ? 1 : 0])
        func add(_ value: some FixedWidthInteger) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        add(UInt32(lines.count))
        for line in lines { add(UInt32(line.count)) }
        if isShort {
            // From one place to the next, as those are small numbers, which gzip then makes smaller still.
            var last = (0 as Int64, 0 as Int64)
            for place in lines.joined() {
                let now = (Int64((place.latitude * step).rounded()), Int64((place.longitude * step).rounded()))
                // The way between two of them can be 360 degrees, too much for 32 bits.
                add(now.0 - last.0)
                add(now.1 - last.1)
                last = now
            }
        } else {
            for number in numbers { add(number.bitPattern) }
        }
        return data
    }

    static func unpack(_ data: Data) -> [[Coordinate]]? {
        var at = data.startIndex
        func read<Value: FixedWidthInteger>(_: Value.Type) -> Value? {
            let end = at + MemoryLayout<Value>.size
            guard end <= data.endIndex else { return nil }
            defer { at = end }
            return data[at..<end].reversed().reduce(0) { $0 << 8 | Value(truncatingIfNeeded: $1) }
        }
        guard let kind = read(UInt8.self), kind <= 1, let count = read(UInt32.self), Int64(count) * 4 <= data.count
        else { return nil }
        // A damaged count can be too large for the 32-bit `Int` of many watches.
        var counts: [Int64] = []
        for _ in 0..<count {
            guard let count = read(UInt32.self) else { return nil }
            counts.append(Int64(count))
        }
        guard data.endIndex - at == counts.reduce(0, +) * 16 else { return nil }
        var last = (0 as Int64, 0 as Int64)
        return counts.map { count in
            (0..<count).compactMap { _ in
                guard let a = read(Int64.self), let b = read(Int64.self) else { return nil }
                if kind == 0 {
                    return Coordinate(
                        latitude: Double(bitPattern: UInt64(bitPattern: a)),
                        longitude: Double(bitPattern: UInt64(bitPattern: b)))
                }
                last = (last.0 &+ a, last.1 &+ b)
                return Coordinate(latitude: Double(last.0) / step, longitude: Double(last.1) / step)
            }
        }
    }
}

/// Something about a hike that doesn't change with every step, on its way to the other device in pieces.
public struct HikePaper: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// A `HandedHike`.
        case hike
        /// `Surroundings`, of a hike without a trail.
        case around
    }

    /// What there is, before it is sent.
    public struct Tag: Sendable, Hashable, Codable {
        public var kind: Kind
        /// Of what is in it, so that nothing is ever put together from two.
        public var hash: String
        public var size: Int
    }

    public let tag: Tag
    public let data: Data

    /// As JSON, packed. It takes a moment, so not on the main thread.
    public init(_ kind: Kind, _ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.init(kind, data: try Gzip.compress(encoder.encode(value)))
    }

    init(_ kind: Kind, data: Data) {
        self.data = data
        let hash = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        tag = Tag(kind: kind, hash: hash, size: data.count)
    }

    public func value<Value: Decodable>(_: Value.Type = Value.self) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Gzip.decompressAvailable(data).data)
    }
}
