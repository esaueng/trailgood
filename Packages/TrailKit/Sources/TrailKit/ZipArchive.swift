import Compression
import Foundation

/// Reads the zip files TrailGood Data writes: stored or deflated entries, no encryption, under 4 GB.
struct ZipArchive {
    enum Problem: Error, Equatable {
        case notAZip
        case missing(String)
        case unsupported(String)
        case damaged(String)
    }

    private struct Entry {
        var method: Int
        var packedSize: Int
        var size: Int
        var headerOffset: Int
    }

    private let data: Data
    private let entries: [String: Entry]

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    init(data: Data) throws {
        self.data = data
        // The end record is 22 bytes plus a comment of up to 65,535.
        guard
            let end = data.range(
                of: Data([0x50, 0x4B, 5, 6]), options: .backwards, in: max(0, data.count - 65_557)..<data.count)?
                .lowerBound, end + 22 <= data.count
        else { throw Problem.notAZip }
        var at = data.little32(end + 16)
        var entries: [String: Entry] = [:]
        for _ in 0..<data.little16(end + 10) {
            guard at + 46 <= data.count, data.little32(at) == 0x0201_4B50 else { throw Problem.notAZip }
            let nameLength = data.little16(at + 28)
            let next = at + 46 + nameLength + data.little16(at + 30) + data.little16(at + 32)
            guard next <= data.count else { throw Problem.notAZip }
            let name = String(decoding: data[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(
                method: data.little16(at + 10), packedSize: data.little32(at + 20), size: data.little32(at + 24),
                headerOffset: data.little32(at + 42))
            at = next
        }
        self.entries = entries
    }

    /// The entry's contents. A stored entry is a view into the mapped file, not a copy.
    func contents(of name: String) throws -> Data {
        guard let entry = entries[name] else { throw Problem.missing(name) }
        let header = entry.headerOffset
        guard header + 30 <= data.count, data.little32(header) == 0x0403_4B50 else { throw Problem.damaged(name) }
        let start = header + 30 + data.little16(header + 26) + data.little16(header + 28)
        guard start + entry.packedSize <= data.count else { throw Problem.damaged(name) }
        guard entry.packedSize > 0 || entry.size == 0 else { throw Problem.damaged(name) }
        let packed = data[start..<(start + entry.packedSize)]
        switch entry.method {
        case 0:
            guard entry.packedSize == entry.size else { throw Problem.damaged(name) }
            return packed
        case 8:
            guard entry.size > 0 else { return Data() }
            // One spare byte shows an entry that holds more than it says.
            var out = Data(count: entry.size + 1)
            let written = out.withUnsafeMutableBytes { target in
                packed.withUnsafeBytes { source in
                    compression_decode_buffer(
                        target.bindMemory(to: UInt8.self).baseAddress!, target.count,
                        source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw Problem.damaged(name) }
            return out.prefix(written)
        default:
            throw Problem.unsupported(name)
        }
    }
}

extension Data {
    fileprivate func little16(_ at: Int) -> Int { Int(self[at]) | Int(self[at + 1]) << 8 }
    fileprivate func little32(_ at: Int) -> Int { little16(at) | little16(at + 2) << 16 }
}
