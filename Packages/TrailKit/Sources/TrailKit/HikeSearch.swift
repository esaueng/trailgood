import Foundation

/// Finds hikes by name, place or region. Made once for all hikes, so that a search is quick while someone types.
public struct HikeSearch: Sendable {
    private struct Words { var name, all: String }
    private let words: [Hike.ID: Words]

    public init(_ hikes: [Hike], regions: [Region]) {
        let names = Dictionary(regions.map { ($0.id, $0.name) }) { first, _ in first }
        words = Dictionary(
            hikes.map { hike in
                let name = Self.plain(hike.name)
                let rest = Self.plain("\(hike.place) \(hike.region.flatMap { names[$0] } ?? "")")
                return (hike.id, Words(name: name, all: "\(name) \(rest)"))
            }
        ) { first, _ in first }
    }

    /// Those with every word of `text`, in the order they came. The ones whose name begins with it are first, then those
    /// that have it in their name: many trails have a name like "Red Trail", and a park has the same name as a trail in it.
    public func find(_ text: String, in hikes: [Nearby]) -> [Nearby] {
        let search = Self.plain(text).split(separator: " ").map(String.init)
        guard !search.isEmpty else { return hikes }
        let start = search.joined(separator: " ")
        var found: [[Nearby]] = [[], [], []]
        for hike in hikes {
            guard let words = words[hike.id], search.allSatisfy({ words.all.contains($0) }) else { continue }
            let rank = words.name.hasPrefix(start) ? 0 : search.allSatisfy { words.name.contains($0) } ? 1 : 2
            found[rank].append(hike)
        }
        return Array(found.joined())
    }

    /// Without capitals, accents and apostrophes, of which a keyboard has two.
    public static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacing(/['’‘`]/, with: "")
    }
}
