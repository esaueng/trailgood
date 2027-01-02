import Foundation
import WaterKit

/// A way over the trails that a hiker has put together, or opened from a file, or one that they have walked before.
///
/// It is kept as the line it follows and not as the trails it uses: those can change with every new pack, and the line
/// is fitted to them again each time (`TrailNetwork.plan`).
public struct Route: Sendable, Hashable, Identifiable, Codable {
    /// Of the saved form. One from a newer app is left alone.
    static let version = 1
    /// Longer names are cut: one from a file can be anything.
    public static let longestName = 80

    public enum Shape: Sendable { case loop, thereAndBack, oneWay }

    public private(set) var version = Route.version
    public var id: UUID
    public var name: String
    /// When it was first saved, Unix seconds. Never shared.
    public var savedAt: Double
    public var line: [Coordinate]
    /// The hiker's own hike that it was made from. They have walked all of it, so it can be followed where there is no trail
    /// we know, too. Nil for one that was drawn or came from a file, however much it looks like it. Never shared.
    public private(set) var walkedOn: HikeRecording.ID?

    public init(
        id: UUID = UUID(), name: String, savedAt: Double, line: [Coordinate], walkedOn: HikeRecording.ID? = nil
    ) {
        self.id = id
        self.walkedOn = walkedOn
        self.name = Self.clean(name)
        self.savedAt = savedAt
        self.line = line
    }

    /// This app can read it, and its line is on the earth.
    var isSound: Bool {
        version <= Route.version
            && line.allSatisfy { (-85...85).contains($0.latitude) && (-180...180).contains($0.longitude) }
    }

    /// Along the line, m.
    public var length: Double { Self.length(of: line) }

    public static func length(of line: some Collection<Coordinate>) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    public var shape: Shape {
        guard let first = line.first, let last = line.last, first.distance(to: last) <= 3 * TrailGraph.snap else {
            return .oneWay
        }
        return Self.isThereAndBack(line) ? .thereAndBack : .loop
    }

    /// What to call one that has no name yet: the hike it uses most and its shape, with a number when there is one.
    public static func suggestedName(for line: [Coordinate], on hike: String?, not taken: [String]) -> String {
        numbered(suggestedName(for: line, on: hike), not: taken)
    }

    /// With a number when there is one of that name.
    public static func numbered(_ name: String, not taken: [String]) -> String {
        taken.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name : name
    }

    /// The name is the one it got by itself, so it changes with the route. One that the hiker gave it stays.
    public func hasSuggestedName(on hike: String?) -> Bool {
        let name = Self.suggestedName(for: line, on: hike)
        guard self.name.hasPrefix(name) else { return false }
        let rest = self.name.dropFirst(name.count)
        return rest.isEmpty || rest.wholeMatch(of: /\ \d+/) != nil
    }

    private static func suggestedName(for line: [Coordinate], on hike: String?) -> String {
        let shape: String =
            switch Route(name: "", savedAt: 0, line: line).shape {
            case .loop: "loop"
            case .thereAndBack: "there and back"
            case .oneWay: "one way"
            }
        return hike.map { "\($0), \(shape)" } ?? "My route"
    }

    /// On one line, without what can't be seen, and not too long.
    public static func clean(_ name: String) -> String {
        let seen = name.unicodeScalars.map { scalar -> Character in
            let isHidden = [.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned]
                .contains(scalar.properties.generalCategory)
            return isHidden ? " " : Character(scalar)
        }
        return String(String(seen).split(separator: " ").joined(separator: " ").prefix(longestName))
    }

    /// The second half of the line is the first one backwards.
    static func isThereAndBack(_ line: [Coordinate]) -> Bool {
        guard line.count >= 3 else { return false }
        let edge = TrailGraph.Edge(line)
        let steps = max(8, min(200, Int(edge.length / 50)))
        return (0...steps).allSatisfy { step in
            let offset = edge.length / 2 * Double(step) / Double(steps)
            // Gaps at junctions can differ a little between the two ways.
            return edge.point(at: offset).distance(to: edge.point(at: edge.length - offset)) <= 2 * TrailGraph.snap
        }
    }
}

/// The saved routes: a file for each. A route is written next to the old one and then takes its place, so being cut off
/// loses nothing.
public struct RouteStore: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    private func file(of id: Route.ID) -> URL { root.appending(path: "\(id.uuidString).json") }

    public func save(_ route: Route) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(route).write(to: file(of: route.id), options: .atomic)
    }

    /// Newest first. What cannot be read, was saved by a newer app, or isn't what its name says, is left alone and out of
    /// the list: saving or deleting it would change the file of another route.
    public func all() -> [Route] {
        let files = (try? files()) ?? []
        return sorted(files.compactMap { file in (try? Data(contentsOf: file)).flatMap { route(in: $0, of: file) } })
    }

    /// The same, but it throws when a file is there and can't be read now, such as on a locked phone. Where the list goes
    /// on to the watch, a route that is only out of reach must not look like one that was deleted.
    func read() throws -> [Route] {
        sorted(
            try files().compactMap { file in
                do { return route(in: try Data(contentsOf: file), of: file) } catch CocoaError.fileReadNoSuchFile {
                    // Deleted just now.
                    return nil
                }
            })
    }

    private func files() throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    private func route(in data: Data, of file: URL) -> Route? {
        guard let route = try? JSONDecoder().decode(Route.self, from: data), route.isSound,
            file.lastPathComponent == self.file(of: route.id).lastPathComponent
        else { return nil }
        return route
    }

    private func sorted(_ routes: [Route]) -> [Route] {
        routes.sorted { ($0.savedAt, $0.id.uuidString) > ($1.savedAt, $1.id.uuidString) }
    }

    public func delete(_ route: Route) throws { try FileManager.default.removeItem(at: file(of: route.id)) }
}
