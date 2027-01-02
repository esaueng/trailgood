import Foundation
import Testing

/// Many watches (Series 6 to 8, SE 2 and the first Ultra) run the app with 32-bit `Int`s. Making one of a number above
/// 2,147,483,647 stops the app there. Neither a Mac nor a simulator has such `Int`s, so no other test can notice it.
struct SmallNumbersTests {
    /// Everything of ours that is in the watch app.
    private static let folders = ["Packages/TrailKit/Sources", "Shared/Sources", "Watch/Sources"]

    private static func tooLarge(_ line: String) -> Bool {
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return false }
        // The time in milliseconds, and the free space as an `Int`.
        return line.contains(/\bU?Int\(.*(1970|ReferenceDate|\* ?1_?000\b)/)
            || line.contains(/\.volumeAvailableCapacity\b/)
    }

    @Test func theWatchMakesNoIntOfALargeNumber() throws {
        let root = URL(filePath: #filePath).appending(path: "../../../../..").standardized
        for folder in Self.folders {
            let files = try #require(
                FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            )
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            #expect(files.count > 10, "\(folder)")
            for file in files {
                for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                    .enumerated()
                {
                    #expect(!Self.tooLarge(line), "\(file.lastPathComponent):\(number + 1) needs an Int64")
                }
            }
        }
    }

    @Test(arguments: [
        #"let name = "\(Int(Date.now.timeIntervalSince1970 * 1000))""#, "keep(list, number: Int(now * 1_000))",
        "return values?.volumeAvailableCapacity",
    ])
    func suchALineIsFound(_ line: String) { #expect(Self.tooLarge(line)) }

    @Test(arguments: [
        "let name = Int64(Date.now.timeIntervalSince1970 * 1000)", "Int((degrees * 100_000).rounded())",
        "forKeys: [.volumeAvailableCapacityKey]",
    ])
    func othersAreFine(_ line: String) { #expect(!Self.tooLarge(line)) }
}
