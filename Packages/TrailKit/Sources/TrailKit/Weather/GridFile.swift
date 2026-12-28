import Foundation
import WaterKit

/// A file with grids, of which only the part that is needed is unpacked. The README of the data project says how it is made.
struct GridFile: Sendable {
    private let data: Data
    private let start: Int
    private let name: String

    /// The most that one part holds when it is unpacked, bytes. The largest is a radar picture, with half a million.
    private static let largest = 8 << 20

    /// The file stays on the disk until a part of it is needed.
    init(_ url: URL) throws(LibraryProblem) {
        name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 8,
            data.prefix(4) == Data("TGWX".utf8)
        else { throw .damaged(url.lastPathComponent) }
        // Some watches count with 32 bits, so it is compared before anything is added to it.
        let size = data[4..<8].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard size <= data.count - 8 else { throw .damaged(url.lastPathComponent) }
        start = 8 + Int(size)
        self.data = data
    }

    func head<Head: Decodable>(_ type: Head.Type) throws(LibraryProblem) -> Head {
        guard let text = try? Gzip.decompress(Data(data[8..<start]), limit: Self.largest),
            let head = try? JSONDecoder().decode(type, from: text)
        else { throw .damaged(name) }
        return head
    }

    /// - Parameter place: Where it begins, counted from the end of the head, and how long it is.
    func part(_ place: [Int]) throws(LibraryProblem) -> Data {
        guard place.count == 2, place[0] >= 0, place[1] > 0, place[0] <= data.count - start,
            place[1] <= data.count - start - place[0],
            let part = try? Gzip.decompress(
                Data(data[start + place[0]..<start + place[0] + place[1]]), limit: Self.largest)
        else { throw .damaged(name) }
        return part
    }
}
