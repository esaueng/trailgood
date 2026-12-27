import Foundation
import Testing

@testable import TrailKit

struct HikeSearchTests {
    private static let hikes = [
        ("1", "Red Trail", "Hartwick Pines State Park", "north"), ("2", "Hartwick Pines Loop", "Grayling", "north"),
        ("3", "Old Red Pine Trail", "Marquette", "west"), ("4", "Père Cheney’s Path", "Beaver Creek", "north"),
    ].map { id, name, place, region in
        var hike = testHike()
        (hike.id, hike.name, hike.place, hike.region) = (id, name, place, region)
        return hike
    }
    private let search: HikeSearch

    init() throws {
        let regions = try [("north", "Northern Lower Peninsula"), ("west", "Western Upper Peninsula")].map { id, name in
            let file = #"{"name":"x","bytes":1,"sha256":"\#(String(repeating: "0", count: 64))"}"#
            let text =
                #"{"id":"\#(id)","name":"\#(name)","counties":[],"bbox":[0,0,1,1],"hikes":1,"trails":\#(file),"basemap":\#(file),"terrain":\#(file)}"#
            return try JSONDecoder().decode(Region.self, from: Data(text.utf8))
        }
        search = HikeSearch(Self.hikes, regions: regions)
    }

    private func find(_ text: String) -> [String] {
        search.find(text, in: Self.hikes.map { Nearby(hike: $0, away: nil) }).map(\.id)
    }

    @Test func namesComeBeforePlaces() {
        #expect(find("hartwick") == ["2", "1"])
        #expect(find("Red") == ["1", "3"])
        #expect(find("red trail") == ["1", "3"])
    }

    @Test func wordsCanBeInAnyOrderAndFromAPlace() {
        #expect(find("pines red") == ["1"])
        #expect(find("red marquette") == ["3"])
        #expect(find("upper peninsula") == ["3"])
        #expect(find("  ") == ["1", "2", "3", "4"])
        #expect(find("blue") == [])
    }

    @Test func accentsAndApostrophesDoNotMatter() {
        for text in ["pere", "PÈRE", "cheney's", "cheneys", "cheney’s"] { #expect(find(text) == ["4"], "\(text)") }
    }
}
