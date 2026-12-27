import Foundation
import WaterKit

/// A way over the trails that a hiker has put together, or opened from a file.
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

    public init(id: UUID = UUID(), name: String, savedAt: Double, line: [Coordinate]) {
        self.id = id
        self.name = Self.clean(name)
        self.savedAt = savedAt
        self.line = line
    }

    /// Along the line, m.
    public var length: Double { Self.length(of: line) }

    static func length(of line: some Collection<Coordinate>) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    public var shape: Shape {
        guard let first = line.first, let last = line.last, first.distance(to: last) <= 3 * TrailGraph.snap else {
            return .oneWay
        }
        return Self.isThereAndBack(line) ? .thereAndBack : .loop
    }

    /// How long it takes, by the rule for every walk. The climb isn't known. Nil when it is more than a day.
    public var hours: Double? { Hike.Walk.hours(length: length) }

    /// What to call one that has no name yet: the hike it uses most and its shape, with a number when there is one.
    public static func suggestedName(for line: [Coordinate], on hike: String?, not taken: [String]) -> String {
        let shape: String =
            switch Route(name: "", savedAt: 0, line: line).shape {
            case .loop: "loop"
            case .thereAndBack: "there and back"
            case .oneWay: "one way"
            }
        let name = hike.map { "\($0), \(shape)" } ?? "My route"
        return taken.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name : name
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

extension Hike.Walk {
    /// Nil for more than 20 miles, which is more than a day.
    static func hours(length: Double) -> Double? {
        let miles = length / 1609.344
        return miles <= 20 ? miles / 2 : nil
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
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                let route = try? JSONDecoder().decode(Route.self, from: data), route.version <= Route.version,
                file.lastPathComponent == self.file(of: route.id).lastPathComponent,
                route.line.allSatisfy({ (-85...85).contains($0.latitude) && (-180...180).contains($0.longitude) })
            else { return nil }
            return route
        }.sorted { ($0.savedAt, $0.id.uuidString) > ($1.savedAt, $1.id.uuidString) }
    }

    public func delete(_ route: Route) throws { try FileManager.default.removeItem(at: file(of: route.id)) }
}
