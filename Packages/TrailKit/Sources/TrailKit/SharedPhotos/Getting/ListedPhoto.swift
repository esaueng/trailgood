import Foundation

/// A photo that another hiker took on a trail, as the service lists it for everybody: share/README.md, "The list of photos". Nobody can
/// tell from it who took it, or on which day.
public struct ListedPhoto: Sendable, Hashable, Identifiable {
    /// A month of a year. Nobody is told more about when a photo was taken.
    public struct Month: Sendable, Hashable, Comparable {
        public let year, month: Int

        /// From "2026-12". Nil for anything else, and for one from before there were such photos.
        init?(_ text: String) {
            let parts = text.utf8.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
            guard parts.map(\.count) == [4, 2], parts.joined().allSatisfy({ (48...57).contains($0) }),
                let year = Int(String(decoding: parts[0], as: UTF8.self)),
                let month = Int(String(decoding: parts[1], as: UTF8.self)), year >= 2015, 1...12 ~= month
            else { return nil }
            (self.year, self.month) = (year, month)
        }

        /// The latest one that it is anywhere on earth.
        static func last(at now: Date) -> Month {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 14 * 3600) ?? .gmt
            let parts = calendar.dateComponents([.year, .month], from: now)
            return Month(year: parts.year ?? 0, month: parts.month ?? 1)
        }

        private init(year: Int, month: Int) { (self.year, self.month) = (year, month) }

        public static func < (a: Month, b: Month) -> Bool { (a.year, a.month) < (b.year, b.month) }
    }

    public let id: String
    public let trail: Hike.ID
    /// On the trail, and not where the hiker stood.
    public let place: Coordinate
    public let month: Month
    /// Of its picture, which is used only if all of this is as it says here.
    let sha256: String
    public let bytes, width, height: Int

    /// The most that the service takes from a phone. What it gives out is smaller.
    static let mostBytes = 1_000_000
    static let longestSide = 1600
}

extension ListedPhoto: Decodable {
    private enum Key: CodingKey { case id, trail, at, month, sha256, bytes, width, height }

    /// Throws when anything about it isn't as it has to be.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func check(_ isGood: Bool, _ key: Key) throws {
            if !isGood { throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "") }
        }
        func isHex(_ text: String, _ count: Int) -> Bool {
            text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        id = try values.decode(String.self, forKey: .id)
        // It becomes the name of a file.
        try check(isHex(id, 32), .id)
        trail = try values.decode(String.self, forKey: .trail)
        try check(
            1...100 ~= trail.utf8.count
                && trail.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }, .trail)
        let at = try values.decode([Double].self, forKey: .at)
        try check(at.count == 2 && HikeLine.latitudes ~= at[0] && HikeLine.longitudes ~= at[1], .at)
        place = Coordinate(latitude: at[0], longitude: at[1])
        let month = Month(try values.decode(String.self, forKey: .month))
        try check(month != nil, .month)
        self.month = month!
        sha256 = try values.decode(String.self, forKey: .sha256)
        try check(isHex(sha256, 64), .sha256)
        bytes = try values.decode(Int.self, forKey: .bytes)
        try check(1...Self.mostBytes ~= bytes, .bytes)
        width = try values.decode(Int.self, forKey: .width)
        try check(1...Self.longestSide ~= width, .width)
        height = try values.decode(Int.self, forKey: .height)
        try check(1...Self.longestSide ~= height, .height)
    }
}

/// The list of all photos, as the service gives it to everybody.
enum PhotoList {
    static let format = 1
    /// Bytes, and photos. The service keeps to the same.
    static let largest = 16 << 20
    static let most = 50_000

    private struct File: Decodable {
        /// One that can't be read is left out, and the others are used.
        struct Entry: Decodable {
            var photo: ListedPhoto?
            init(from decoder: any Decoder) { photo = try? ListedPhoto(from: decoder) }
        }
        var format: Int
        var photos: [ListedPhoto] = []

        private enum Key: CodingKey { case format, photos }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            format = try values.decode(Int.self, forKey: .format)
            var all = try values.nestedUnkeyedContainer(forKey: .photos)
            var seen = 0
            // The others aren't even looked at.
            while !all.isAtEnd, seen < PhotoList.most {
                seen += 1
                if let photo = try all.decode(Entry.self).photo { photos.append(photo) }
            }
        }
    }

    /// In the order of the list. Throws when it isn't such a list at all.
    static func read(_ data: Data, at now: Date = .now) throws -> [ListedPhoto] {
        guard data.count <= largest else { throw CocoaError(.fileReadTooLarge) }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.format == format else { throw CocoaError(.fileReadCorruptFile) }
        let last = ListedPhoto.Month.last(at: now)
        var ids: Set<ListedPhoto.ID> = []
        return file.photos.filter { $0.month <= last && ids.insert($0.id).inserted }
    }
}
