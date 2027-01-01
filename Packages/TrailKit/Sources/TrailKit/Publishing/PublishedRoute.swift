import CryptoKit
import Foundation

/// Routes that hikers offer to others: share/README.md, "Publishing a route", has the contract with the service.
public enum PublishedRoutes {
    /// Turns the whole thing on. Until then the app shows nothing of it and asks for nothing. It needs the service, a key
    /// (`SigningKey.forRoutes`) and the privacy policy: share/README.md, "Going live with routes".
    public static let isLive = false
}

/// A route as other hikers get it: a name, a length and a line on trails that are on everybody's map. Nobody can tell from it who
/// made it, when, or who has hiked it.
public struct PublishedRoute: Sendable, Hashable, Codable, Identifiable {
    /// Made by chance for publishing it. Not the one it has among the hiker's own routes, as that goes along in no other way.
    public let id: String
    public let name: String
    /// Along the trails, whole m. Everybody is shown this one: who publishes it, and who gets it.
    public let length: Int
    /// An encoded polyline (`RouteLine`).
    public let line: String

    public init(id: String, name: String, length: Int, line: String) {
        (self.id, self.name, self.length, self.line) = (id, name, length, line)
    }

    static func newID() -> String { SymmetricKey(size: .bits128).withUnsafeBytes { $0.hex } }

    /// To look at it like any route: it is laid on the trails and checked against the closures that are on this iPhone.
    public var route: Route? {
        guard let places = RouteLine.decode(line), places.count >= 2, let data = Data(hex: id), data.count == 16
        else { return nil }
        let uuid = data.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return Route(id: uuid, name: name, savedAt: 0, line: places)
    }

    // MARK: What the service takes

    static let longestName = 80
    static let lengths = 400...160_000
    static let mostPlaces = 4000
    /// Bytes of the whole request.
    static let largest = 40 * 1024

    /// Whether the service takes this length for this line, which is thinned.
    static func fits(_ length: Int, _ line: [Coordinate]) -> Bool {
        let own = Route.length(of: line)
        return (0.98 * own - 25...1.2 * own + 50).contains(Double(length))
    }

    /// What is signed. None of the parts can have a line feed in it.
    func message(key: String) -> Data { Data("TrailGood route 1\n\(key)\n\(id)\n\(length)\n\(line)\n\(name)".utf8) }

    /// Whether others can be shown this name: letters, digits and punctuation that one can see, and nothing that looks like a link.
    /// The same rules are in share/routes/route.js.
    public static func isName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= longestName,
            scalars == Array(name.precomposedStringWithCanonicalMapping.unicodeScalars),
            scalars.first != " ", scalars.last != " ", !name.contains("  "), scalars.allSatisfy(isAllowed),
            scalars.contains(where: { isLetter($0) || isDigit($0) })
        else { return false }
        // So many marks over one letter are there to spill over other lines.
        for index in scalars.indices.dropFirst(2) where scalars[index - 2...index].allSatisfy(isMark) { return false }
        let small = name.lowercased()
        if small.contains("://") || small.contains("www.") || small.contains("@") { return false }
        for index in scalars.indices.dropFirst().dropLast(2) where scalars[index] == "." {
            let before = scalars[index - 1]
            if isLetter(before) || isDigit(before), isLetter(scalars[index + 1]), isLetter(scalars[index + 2]) {
                return false
            }
        }
        return true
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isDefaultIgnorableCodePoint { return false }
        return switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
            .finalPunctuation, .otherPunctuation:
            true
        default: scalar == " " || scalar == "+" || isLetter(scalar) || isMark(scalar) || isDigit(scalar)
        }
    }
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter]
            .contains(scalar.properties.generalCategory)
    }
    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar.properties.generalCategory)
    }
    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        [.decimalNumber, .letterNumber, .otherNumber].contains(scalar.properties.generalCategory)
    }
}

/// A line as short text: an encoded polyline with five decimals.
enum RouteLine {
    /// The places rounded as they are written, without those that are then the same as the one before.
    static func rounded(_ line: [Coordinate]) -> [Coordinate] {
        var steps: [(Int, Int)] = []
        for place in line {
            let step = (Int((place.latitude * 1e5).rounded()), Int((place.longitude * 1e5).rounded()))
            if steps.last.map({ $0 != step }) ?? true { steps.append(step) }
        }
        return steps.map { Coordinate(latitude: Double($0.0) / 1e5, longitude: Double($0.1) / 1e5) }
    }

    /// The line without the places that are closer to the rest of it than `tolerance`, m. The same way round.
    static func thinned(_ line: [Coordinate], _ tolerance: Double) -> [Coordinate] {
        guard line.count > 2 else { return line }
        var isKept = [Bool](repeating: false, count: line.count)
        (isKept[0], isKept[line.count - 1]) = (true, true)
        var parts = [(0, line.count - 1)]
        while let (from, to) = parts.popLast() {
            guard to - from > 1 else { continue }
            let chord = [line[from], line[to]]
            var (worst, at) = (-1.0, from)
            for index in from + 1..<to {
                let distance = line[index].distance(to: chord)
                if distance > worst { (worst, at) = (distance, index) }
            }
            guard worst > tolerance else { continue }
            isKept[at] = true
            parts += [(from, at), (at, to)]
        }
        return zip(line, isKept).filter(\.1).map(\.0)
    }

    static func encode(_ line: [Coordinate]) -> String {
        var text: [UInt8] = []
        var before = (0, 0)
        func add(_ step: Int) {
            var left = step < 0 ? ~(step << 1) : step << 1
            while left >= 32 {
                text.append(UInt8(32 | (left & 31)) + 63)
                left >>= 5
            }
            text.append(UInt8(left) + 63)
        }
        for place in line {
            let now = (Int((place.latitude * 1e5).rounded()), Int((place.longitude * 1e5).rounded()))
            add(now.0 - before.0)
            add(now.1 - before.1)
            before = now
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// Nil when it isn't one, or has more places than any route may have.
    static func decode(_ text: String) -> [Coordinate]? {
        var places: [Coordinate] = []
        var now = (0, 0)
        var left = text.utf8[...]
        func next() -> Int? {
            var value = 0
            for part in 0..<6 {
                guard let letter = left.popFirst(), (63...126).contains(letter) else { return nil }
                let five = Int(letter) - 63
                value |= (five & 31) << (5 * part)
                if five < 32 { return value & 1 == 1 ? ~(value >> 1) : value >> 1 }
            }
            return nil
        }
        while !left.isEmpty {
            guard let latitude = next(), let longitude = next(), places.count < PublishedRoute.mostPlaces else {
                return nil
            }
            now = (now.0 + latitude, now.1 + longitude)
            guard abs(now.0) <= 85 * 100_000, abs(now.1) <= 180 * 100_000 else { return nil }
            places.append(Coordinate(latitude: Double(now.0) / 1e5, longitude: Double(now.1) / 1e5))
        }
        return places
    }
}
