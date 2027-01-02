import Foundation
import Testing

@MainActor
struct TestEditionCleanupTests {
    @Test func theLastEditionCopyRemovesItsFiles() throws {
        let parent = TestFolder()
        let directory: URL
        do {
            let copy: TestEdition
            do {
                let edition = try TestEdition(in: parent.url)
                copy = edition
            }
            directory = copy.folder.deletingLastPathComponent()
            withExtendedLifetime(copy) {
                #expect(FileManager.default.fileExists(atPath: copy.folder.appending(path: "index-1.json").path))
            }
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func aFailedEditionRemovesTheFilesItAlreadyCopied() throws {
        let parent = TestFolder()
        let missing = parent.url.appending(path: "missing.pmtiles")
        #expect(throws: CocoaError.self) {
            try TestEdition(watchMaps: [TestEdition.northeast: missing], in: parent.url)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.url.path).isEmpty)
    }
}
