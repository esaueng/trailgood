import CryptoKit
import Foundation

/// A file of an edition, as it is downloaded.
struct AppFile: Sendable, Hashable, Codable {
    var name: String
    var bytes: Int
    var sha256: String

    /// The name goes into an address and the hash into a file name, so neither can hold anything that leads elsewhere.
    var isSafe: Bool {
        name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\-]{0,150}/) != nil && !name.contains("..")
            && (1...AppIndex.largestFile).contains(bytes) && sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil
    }

    /// One that a map is good without. What is wrong with it doesn't cost anyone the new trails and closures: then it isn't there.
    struct Extra: Decodable {
        let file: AppFile?

        init(from decoder: Decoder) throws {
            let file = try? AppFile(from: decoder)
            self.file = file?.isSafe == true ? file : nil
        }
    }
}

/// A part of the state with a map of its own.
public struct Region: Sendable, Hashable, Identifiable, Decodable {
    public let id: String
    public let name: String
    public let counties: [String]
    /// How many hikes it has.
    public let hikes: Int
    /// The area of its map.
    public let area: Area
    let trails: AppFile
    let basemap: AppFile
    let terrain: AppFile
    /// The height lines. Nil in an edition from before there were any, when they could not be made, or when what it says
    /// about them can't be used.
    let contours: AppFile?
    /// The watch's map of it from close up. Nil for the same reasons, and when it goes by any other name than its own: whatever else the
    /// index names, no other file is ever taken for one.
    let watch: AppFile?

    /// What its map takes to download, and on the phone.
    public var mapBytes: Int { map.bytes }
    /// Its whole map.
    var map: LibraryStore.Map { LibraryStore.Map(basemap: basemap, terrain: terrain, contours: contours) }

    public struct Area: Sendable, Hashable, Decodable {
        public let west, south, east, north: Double

        public init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            west = try values.decode(Double.self)
            south = try values.decode(Double.self)
            east = try values.decode(Double.self)
            north = try values.decode(Double.self)
            guard west < east, south < north, abs(south) <= 90, abs(north) <= 90 else {
                throw DecodingError.dataCorruptedError(in: values, debugDescription: "Not an area")
            }
        }

        public func contains(_ place: Coordinate) -> Bool {
            (west...east).contains(place.longitude) && (south...north).contains(place.latitude)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, counties, hikes, trails, basemap, terrain, contours, watch
        case area = "bbox"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        counties = try values.decode([String].self, forKey: .counties)
        hikes = try values.decode(Int.self, forKey: .hikes)
        area = try values.decode(Area.self, forKey: .area)
        trails = try values.decode(AppFile.self, forKey: .trails)
        basemap = try values.decode(AppFile.self, forKey: .basemap)
        terrain = try values.decode(AppFile.self, forKey: .terrain)
        contours = try values.decodeIfPresent(AppFile.Extra.self, forKey: .contours)?.file
        let watch = try values.decodeIfPresent(AppFile.Extra.self, forKey: .watch)?.file
        self.watch = if let watch, watch.name == "watch-\(id)-\(watch.sha256.prefix(16)).pmtiles" { watch } else { nil }
    }
}

/// A key whose signature the app trusts. There can be more than one, so that a key can be replaced: first an app that
/// knows both, then editions signed with the new one.
public struct SigningKey: Sendable {
    let id: String
    let key: Curve25519.Signing.PublicKey

    /// - Parameter base64: The 32 bytes of an Ed25519 public key.
    public init?(id: String, base64: String) {
        guard let raw = Data(base64Encoded: base64),
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
        else { return nil }
        (self.id, self.key) = (id, key)
    }
}

/// What an edition of the data consists of. Only made from a signed index.
struct AppIndex: Sendable {
    static let format = 1
    static let name = "index-1.json"
    /// Far more than it needs, 10 kB. Nothing larger is read, as its size isn't known before.
    static let largest = 2 << 20
    static let largestFile = 1 << 30

    /// Only grows.
    let edition: Int
    let published: Date
    let catalog, closures, attribution, overview: AppFile
    let regions: [Region]
    /// As it came, to keep and to check again.
    let signed: Data

    /// What every phone has: all but the maps of the regions.
    var stateFiles: [AppFile] { trailFiles + [overview] }
    /// What every watch has: that without the coarse map, as it draws its own.
    var trailFiles: [AppFile] { [catalog, closures, attribution] + regions.map(\.trails) }

    private struct Envelope: Decodable {
        struct Signature: Decodable { var key: String, ed25519: String }
        var payload: String
        var signatures: [Signature]
    }
    private struct Format: Decodable { var format: Int }
    private struct Payload: Decodable {
        var edition: Int
        var published: String
        var catalog, closures, attribution, overview: AppFile
        var regions: [Region]
    }

    /// What is inside of a signed text, once one of `keys` has signed for all of it.
    static func payload(of signed: Data, keys: [SigningKey]) throws(LibraryProblem) -> Data {
        guard signed.count <= largest, let envelope = try? JSONDecoder().decode(Envelope.self, from: signed),
            let payload = Data(base64Encoded: envelope.payload)
        else { throw .notSigned }
        let isSigned = envelope.signatures.contains { signature in
            guard let bytes = Data(base64Encoded: signature.ed25519) else { return false }
            return keys.contains { $0.id == signature.key && $0.key.isValidSignature(bytes, for: payload) }
        }
        guard isSigned else { throw .notSigned }
        return payload
    }

    /// Nothing in it is looked at before one of `keys` has signed for all of it.
    init(signed: Data, keys: [SigningKey]) throws(LibraryProblem) {
        let payload = try Self.payload(of: signed, keys: keys)
        guard let format = try? JSONDecoder().decode(Format.self, from: payload).format else {
            throw .damaged(Self.name)
        }
        guard format == Self.format else { throw .newerFormat }
        guard let index = try? JSONDecoder().decode(Payload.self, from: payload),
            let published = Date(timestamp: index.published), index.edition > 0
        else { throw .damaged(Self.name) }
        (edition, self.published) = (index.edition, published)
        (catalog, closures, attribution) = (index.catalog, index.closures, index.attribution)
        (overview, regions, self.signed) = (index.overview, index.regions, signed)
        guard !regions.isEmpty, Set(regions.map(\.id)).count == regions.count,
            regions.allSatisfy({ $0.id.wholeMatch(of: /[a-z0-9\-]{1,60}/) != nil }),
            (stateFiles + regions.flatMap(\.map.files)).allSatisfy(\.isSafe)
        else { throw .damaged(Self.name) }
    }
}

extension Date {
    /// "2026-12-27T16:39:31+00:00", or with a Z.
    init?(timestamp: String) {
        guard let date = try? Date(timestamp, strategy: .iso8601) else { return nil }
        self = date
    }
}

/// Why something with the trails or a map did not work, in words for the hiker.
public enum LibraryProblem: LocalizedError, Hashable {
    /// Not from TrailGood, or changed on the way.
    case notSigned
    case newerFormat
    /// Older than what is on the phone, so it is not used.
    case older
    case damaged(String)
    /// The server doesn't have the file.
    case missing(String)
    case noConnection
    /// How much has to be free, bytes.
    case noSpace(Int)
    /// The hike under way needs it.
    case inUse
    case noRegion
    /// Not even the data that comes with the app can be read.
    case nothing
    case other(String)

    public var errorDescription: String? {
        switch self {
        case .notSigned, .older: "The new trail data can’t be trusted, so TrailGood doesn’t use it."
        case .newerFormat: "The new trail data needs a newer version of TrailGood."
        case .damaged: "This didn’t arrive whole. Try again."
        case .missing: "This isn’t there to download right now. Try again later."
        case .noConnection: "No connection. It goes on when there is one."
        case .noSpace(let bytes):
            "Your iPhone is too full. Free \(bytes.formatted(.byteCount(style: .file))) and try again."
        case .inUse: "You need this map for the hike you are on."
        case .noRegion: "This region isn’t there any more."
        case .nothing: "TrailGood can’t read its trails. Look for an update of the app. Your hikes are still saved."
        case .other: "That didn’t work. Try again."
        }
    }

    /// It is wrong on the server, so trying again right away doesn't help.
    var isOfTheFile: Bool {
        switch self {
        case .missing, .damaged: true
        default: false
        }
    }

    init(_ error: any Error) {
        switch error {
        case let problem as LibraryProblem: self = problem
        case let error as CocoaError where error.code == .fileWriteOutOfSpace: self = .noSpace(FreeSpace.kept)
        case let error as POSIXError where error.code == .ENOSPC || error.code == .EDQUOT:
            self = .noSpace(FreeSpace.kept)
        case let error as URLError where error.code == .cannotWriteToFile || error.code == .cannotCreateFile:
            self = .noSpace(FreeSpace.kept)
        case is URLError: self = .noConnection
        default: self = .other("\((error as NSError).domain) \((error as NSError).code)")
        }
    }
}
