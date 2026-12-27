import Foundation

#if canImport(FoundationXML)
    import FoundationXML
#endif

/// Routes as GPX 1.1, to share and to open.
///
/// A shared file has the name of the route and its line. Nothing in it says who made it, on what, when or where they are.
public enum RouteFile {
    public static func string(_ route: Route) -> String {
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="TrailGood" xmlns="http://www.topografix.com/GPX/1/1">
              <trk>
                <name>\(HikeGPX.escape(route.name))</name>
                <type>hiking</type>
                <trkseg>

            """
        for place in route.line {
            xml += "      <trkpt lat=\"\(number(place.latitude))\" lon=\"\(number(place.longitude))\"></trkpt>\n"
        }
        return xml + "    </trkseg>\n  </trk>\n</gpx>\n"
    }

    /// Six decimals are 4 inches. Always with a point, whatever the phone's language.
    private static func number(_ degrees: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), degrees)
    }

    public enum Problem: Error, Hashable {
        case tooLarge
        /// Not GPX, or damaged.
        case unreadable
        /// GPX, but without a line.
        case noLine
    }

    /// What a file says. Not checked against any trail yet.
    public struct Opened: Sendable, Hashable {
        /// Empty when the file has none.
        public var name: String
        public var line: [Coordinate]
        /// There are more tracks or routes in the file, or parts of one with a gap between. Only the longest is opened.
        public var hasMore = false
    }

    /// 20 MB. A day's track with a place every second is about 5.
    public static let largest = 20_000_000
    static let mostPoints = 200_000
    /// Longer than the longest trail here there and back, m.
    static let longest = 500_000.0
    /// Apps begin a new part of a track after a pause. No further apart than this, m, it goes on where the last one ended.
    static let gap = 30.0

    /// Reads a file from anywhere. It can be anything, so its size is looked at before it is read.
    public static func open(_ url: URL) throws(Problem) -> Opened {
        guard let file = try? FileHandle(forReadingFrom: url) else { throw .unreadable }
        defer { try? file.close() }
        // One more than allowed tells that there is more, whatever the file system says about its size.
        guard let data = try? file.read(upToCount: largest + 1) else { throw .unreadable }
        return try read(data)
    }

    public static func read(_ data: Data) throws(Problem) -> Opened {
        guard data.count <= largest else { throw .tooLarge }
        // In UTF-8 or a relative of it, so that what is looked for next can't hide in another encoding.
        guard !data.contains(0) else { throw .unreadable }
        // GPX has no use for these. They can make a small file huge, or point to other files.
        for word in ["<!DOCTYPE", "<!ENTITY"] where data.range(of: Data(word.utf8)) != nil { throw .unreadable }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        let isWhole = parser.parse()
        if let problem = reader.problem { throw problem }
        guard isWhole, reader.isGPX else { throw .unreadable }
        // A track is where to walk. The points of a route can be miles apart, so it only counts without one.
        let lines = [reader.tracks, reader.routes].map { $0.filter { $0.line.count >= 2 } }.first { !$0.isEmpty } ?? []
        let measured = lines.map { ($0, length: Route.length(of: $0.line)) }
        guard let best = measured.max(by: { $0.length < $1.length }), best.length > 0 else { throw .noLine }
        guard best.length <= longest else { throw .tooLarge }
        return Opened(name: Route.clean(best.0.name), line: best.0.line, hasMore: lines.count > 1)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var isGPX = false
        var tracks: [(name: String, line: [Coordinate])] = []
        var routes: [(name: String, line: [Coordinate])] = []
        var problem: Problem?
        private var path: [String] = []
        private var points = 0
        private var isNewPart = false

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String]
        ) {
            if path.isEmpty {
                isGPX = name == "gpx"
                if !isGPX { return stop(parser, .unreadable) }
            }
            path.append(name)
            // Nothing in GPX is nested this deep.
            if path.count > 30 { return stop(parser, .unreadable) }
            switch path.dropFirst() {
            case ["trk"]: tracks.append(("", []))
            case ["rte"]: routes.append(("", []))
            case ["trk", "trkseg"]: isNewPart = true
            case ["trk", "trkseg", "trkpt"], ["rte", "rtept"]:
                points += 1
                if points > mostPoints { return stop(parser, .tooLarge) }
                guard let latitude = attributes["lat"].flatMap(Double.init), (-85...85).contains(latitude),
                    let longitude = attributes["lon"].flatMap(Double.init), (-180...180).contains(longitude)
                else { return stop(parser, .unreadable) }
                let place = Coordinate(latitude: latitude, longitude: longitude)
                if name == "trkpt" {
                    // Nobody has said how to get over a gap, so nothing is drawn there.
                    if isNewPart, let last = tracks[tracks.count - 1].line.last, last.distance(to: place) > gap {
                        tracks.append((tracks[tracks.count - 1].name, []))
                    }
                    isNewPart = false
                    tracks[tracks.count - 1].line.append(place)
                } else {
                    routes[routes.count - 1].line.append(place)
                }
            default: break
            }
        }

        func parser(
            _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
        ) { path.removeLast() }

        func parser(_ parser: XMLParser, foundCharacters text: String) { add(text) }

        func parser(_ parser: XMLParser, foundCDATA data: Data) { add(String(decoding: data, as: UTF8.self)) }

        private func add(_ text: String) {
            switch path.dropFirst() {
            case ["trk", "name"]: Self.add(text, to: &tracks[tracks.count - 1].name)
            case ["rte", "name"]: Self.add(text, to: &routes[routes.count - 1].name)
            default: break
            }
        }

        /// More than a name can have is not kept.
        private static func add(_ text: String, to name: inout String) {
            if name.utf8.count < 1000 { name += text.prefix(1000) }
        }

        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            stop(parser, .unreadable)
        }

        private func stop(_ parser: XMLParser, _ problem: Problem) {
            if self.problem == nil { self.problem = problem }
            parser.abortParsing()
        }
    }
}
