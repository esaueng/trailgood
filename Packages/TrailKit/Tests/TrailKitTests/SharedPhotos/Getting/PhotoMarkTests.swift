import Foundation
import Testing

@testable import TrailKit

struct PhotoMarkTests {
    /// At these distances along a line, m.
    private func marks(_ places: [Double], apart distance: Double) throws -> [[Int]] {
        let photos = try PhotoList.read(
            photoList(
                places.enumerated().map {
                    let place = at($1, 0)
                    return photoEntry(photoID($0 + 1), at: [place.latitude, place.longitude])
                }))
        let marks = PhotoMark.all(photos.map { PlacedPhoto(photo: $0, fromStart: nil) }, apart: distance)
        for mark in marks { #expect(mark.place == photos.first { $0.id == mark.photos[0] }?.place) }
        return marks.map { $0.photos.map { Int($0, radix: 16)! } }
    }

    @Test func thoseCloseTogetherAreOneSign() throws {
        #expect(try marks([0, 40, 90, 160, 300], apart: 100) == [[1, 2, 3], [4], [5]])
        #expect(try marks([0, 40, 90, 160, 300], apart: 10) == [[1], [2], [3], [4], [5]])
        #expect(try marks([0, 40, 90, 160, 300], apart: 1000) == [[1, 2, 3, 4, 5]])
        #expect(try marks([], apart: 100).isEmpty)
    }

    /// Else a long row of photos would become one sign at its beginning.
    @Test func aRowDoesNotGrowTogether() throws {
        #expect(try marks([0, 60, 120, 180, 240], apart: 100) == [[1, 2], [3, 4], [5]])
    }

    /// Each photo is in one sign, and no two signs are on top of each other.
    @Test func threeHundredStayApart() throws {
        let all = try marks((0..<300).map { Double($0) * 7 }, apart: 120)
        #expect(all.flatMap(\.self).sorted() == Array(1...300))
        #expect(all.count == 17)
    }
}
