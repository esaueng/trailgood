import Foundation
import Synchronization

/// The forecast for the whole state on the disk. A look at a place reads the few hundred points around it and nothing else.
final class ForecastGrid: Sendable {
    private struct Head: Decodable {
        struct Field: Decodable {
            var name: String
            var step, zero: Double?
            var levels: [Double]?
            var names: [String]?
            var delta: [String]
            var from, to: [Int]
        }
        var format: Int
        var kind: String
        var run: Int
        var west, south, d_lon, d_lat: Double
        var nx, ny, tile: Int
        var fields: [Field]
        var tiles: [[Int]?]
    }

    enum Field: String, CaseIterable {
        case temperature, feels, wind, gust, clouds, chance, water, snow, kind, thunder, high, fog

        var isOptional: Bool { self == .high || self == .fog }
    }

    /// The numbers of a tile, by field, then by time, then by point.
    private struct Tile {
        /// Where each point of the tile is among those with values. -1 for one without.
        var places: [Int]
        var count: Int
        var numbers: [[UInt8]]
    }

    /// When the model ran.
    let run: Date
    private let file: GridFile
    private let head: Head
    private let positions: [Field: Int]
    /// The last tiles that were read. Two places next to each other are often in two of them.
    private let recent = Mutex<[(number: Int, tile: Tile)]>([])
    private static let kept = 4

    init(_ url: URL) throws(LibraryProblem) {
        file = try GridFile(url)
        head = try file.head(Head.self)
        let head = head
        guard head.format == 1 else { throw .newerFormat }
        // Before anything is worked out with them: larger ones would end the app.
        guard head.kind == "forecast", (2...4096).contains(head.nx), (2...4096).contains(head.ny),
            (1...64).contains(head.tile)
        else { throw .damaged(url.lastPathComponent) }
        let across = (head.nx + head.tile - 1) / head.tile
        let up = (head.ny + head.tile - 1) / head.tile
        let found = Dictionary(
            head.fields.enumerated().compactMap { number, field in Field(rawValue: field.name).map { ($0, number) } },
            uniquingKeysWith: { first, _ in first })
        guard head.d_lat > 0, head.d_lon > 0, head.tiles.count == across * up,
            Field.allCases.allSatisfy({ $0.isOptional || found[$0] != nil }),
            Self.fits(found.mapValues { head.fields[$0] })
        else { throw .damaged(url.lastPathComponent) }
        positions = found
        run = Date(timeIntervalSince1970: Double(head.run))
    }

    /// The fields fit together, so that whoever looks up a place finds a value of each for every time. A signature says who made a
    /// file, and not that it was made without a mistake.
    private static func fits(_ fields: [Field: Head.Field]) -> Bool {
        func areAlike(_ names: [Field]) -> Bool {
            names.allSatisfy { fields[$0]?.from == fields[names[0]]?.from && fields[$0]?.to == fields[names[0]]?.to }
        }
        /// One moment after the other.
        func areMoments(_ field: Head.Field) -> Bool {
            field.from == field.to && zip(field.from, field.from.dropFirst()).allSatisfy(<)
        }
        /// Times that follow each other without a gap, from the first moment to the last.
        func areSpans(_ field: Head.Field, over moments: Head.Field) -> Bool {
            zip(field.from, field.to).allSatisfy(<) && zip(field.to, field.from.dropFirst()).allSatisfy(==)
                && field.from[0] <= moments.from[0] && field.to.last! >= moments.from.last!
        }
        for (name, field) in fields {
            guard !field.from.isEmpty, field.from.count == field.to.count else { return false }
            switch name {
            case .kind, .fog: guard field.names?.isEmpty == false else { return false }
            default:
                guard field.levels.map({ !$0.isEmpty }) ?? (field.step != nil && field.zero != nil) else {
                    return false
                }
            }
        }
        guard let moments = fields[.temperature], let chance = fields[.chance], let thunder = fields[.thunder] else {
            return false
        }
        return areAlike([.temperature, .feels, .wind, .gust, .clouds]) && areMoments(moments) && moments.from.count > 1
            && areAlike([.chance, .water, .snow, .kind]) && areSpans(chance, over: moments)
            && areSpans(thunder, over: moments) && fields[.fog].map(areMoments) ?? true
            && fields[.high].map { zip($0.from, $0.to).allSatisfy(<) && zip($0.to, $0.from.dropFirst()).allSatisfy(<=) }
                ?? true
    }

    /// The times of a field. For a moment both ends are the same.
    func times(of field: Field) -> [(from: Date, to: Date)] {
        guard let number = positions[field] else { return [] }
        let times = head.fields[number]
        return zip(times.from, times.to).map {
            (run.addingTimeInterval(Double($0) * 3600), run.addingTimeInterval(Double($1) * 3600))
        }
    }

    /// The four points around a place that have values, and how much each counts there. Together they count 1.
    struct Around {
        fileprivate struct Corner {
            var tile, index: Int
            var weight: Double
        }
        fileprivate var corners: [Corner]
    }

    /// Nil where there is no forecast: outside Michigan and far out on the lakes.
    func around(_ place: Coordinate) throws(LibraryProblem) -> Around? {
        let x = (place.longitude - head.west) / head.d_lon
        let y = (place.latitude - head.south) / head.d_lat
        guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < Double(head.nx - 1), y < Double(head.ny - 1) else {
            return nil
        }
        let (column, row) = (Int(x), Int(y))
        let (right, up) = (x - Double(column), y - Double(row))
        var corners: [Around.Corner] = []
        for (i, j, weight) in [
            (column, row, (1 - right) * (1 - up)), (column + 1, row, right * (1 - up)),
            (column, row + 1, (1 - right) * up), (column + 1, row + 1, right * up),
        ] {
            let across = (head.nx + head.tile - 1) / head.tile
            let number = j / head.tile * across + i / head.tile
            guard let tile = try tile(number) else { continue }
            let width = min(head.tile, head.nx - i / head.tile * head.tile)
            let index = tile.places[j % head.tile * width + i % head.tile]
            if index >= 0 { corners.append(.init(tile: number, index: index, weight: weight)) }
        }
        // Near the edge of the forecast some have no value. A place that is closer to those has none either.
        let known = corners.reduce(0) { $0 + $1.weight }
        guard known >= 0.5 else { return nil }
        for number in corners.indices { corners[number].weight /= known }
        return Around(corners: corners)
    }

    /// A field at every one of its times, in its unit.
    func values(of field: Field, _ around: Around) throws(LibraryProblem) -> [Double] {
        guard let number = positions[field] else { return [] }
        let about = head.fields[number]
        var sums = [Double](repeating: 0, count: about.from.count)
        for corner in around.corners {
            guard let tile = try tile(corner.tile) else { continue }
            for time in sums.indices {
                let raw = Int(tile.numbers[number][time * tile.count + corner.index])
                let value: Double =
                    if let levels = about.levels {
                        levels[min(raw, levels.count - 1)]
                    } else {
                        (about.zero ?? 0) + (about.step ?? 1) * Double(raw)
                    }
                sums[time] += value * corner.weight
            }
        }
        return sums
    }

    /// A field with names instead of numbers, at every one of its times, from the point that counts most. With `skipping`, from the
    /// one that counts most among those with another name.
    func names(of field: Field, _ around: Around, skipping: String? = nil) throws(LibraryProblem) -> [String?] {
        guard let number = positions[field], let names = head.fields[number].names else { return [] }
        var found = [String?](repeating: nil, count: head.fields[number].from.count)
        for corner in around.corners.sorted(by: { $0.weight > $1.weight }) {
            guard let tile = try tile(corner.tile) else { continue }
            for time in found.indices where found[time] == nil {
                let raw = Int(tile.numbers[number][time * tile.count + corner.index])
                if names.indices.contains(raw), names[raw] != skipping { found[time] = names[raw] }
            }
        }
        return found
    }

    private func tile(_ number: Int) throws(LibraryProblem) -> Tile? {
        guard let place = head.tiles[number] else { return nil }
        if let tile = recent.withLock({ $0.first { $0.number == number }?.tile }) { return tile }
        let tile = try read(number, file.part(place))
        recent.withLock { recent in
            guard !recent.contains(where: { $0.number == number }) else { return }
            recent.append((number, tile))
            if recent.count > Self.kept { recent.removeFirst() }
        }
        return tile
    }

    private func read(_ number: Int, _ data: Data) throws(LibraryProblem) -> Tile {
        let across = (head.nx + head.tile - 1) / head.tile
        let size =
            min(head.tile, head.nx - number % across * head.tile)
            * min(head.tile, head.ny - number / across * head.tile)
        let bytes = [UInt8](data)
        guard bytes.count >= size else { throw .damaged("forecast") }
        var tile = Tile(places: [], count: 0, numbers: [])
        for isKnown in bytes[..<size] {
            tile.places.append(isKnown == 1 ? tile.count : -1)
            if isKnown == 1 { tile.count += 1 }
        }
        let count = tile.count
        guard count > 0, bytes.count == size + head.fields.reduce(0, { $0 + $1.from.count * count }) else {
            throw .damaged("forecast")
        }
        var at = size
        for field in head.fields {
            let all = field.from.count * count
            var numbers = Array(bytes[at..<at + all])
            at += all
            for step in field.delta.reversed() {
                switch step {
                case "place":
                    for index in numbers.indices where index % count > 0 { numbers[index] &+= numbers[index - 1] }
                case "time":
                    for index in numbers.indices.dropFirst(count) { numbers[index] &+= numbers[index - count] }
                default:
                    guard let other = head.fields.firstIndex(where: { $0.name == step }), other < tile.numbers.count,
                        tile.numbers[other].count == all
                    else { throw .damaged("forecast") }
                    for index in numbers.indices { numbers[index] &+= tile.numbers[other][index] }
                }
            }
            tile.numbers.append(numbers)
        }
        return tile
    }

    /// Reads all of it once, before it takes the place of one that works.
    func check() throws {
        for (number, place) in head.tiles.enumerated() {
            try Task.checkCancellation()
            if let place { _ = try read(number, file.part(place)) }
        }
    }
}
