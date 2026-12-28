import Foundation
import Testing

@testable import TrailKit

/// "Forget what it learned" never says that it worked when it didn't.
@MainActor
struct PacesTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "Pace/pace.json") }

    private func paces() -> Paces {
        Paces(
            hikes: HikeStore(root: folder.appending(path: "Hikes")),
            store: PaceStore(folder: folder.appending(path: "Pace")))
    }

    private func allow(_ isAllowed: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: isAllowed ? 0o600 : 0], ofItemAtPath: file.path)
    }

    @Test func whatCannotBeReadIsNotForgotten() async throws {
        let paces = paces()
        #expect(await paces.set(byHand: 1.2))
        #expect(paces.pace.level == 1.2)
        var told = 0
        paces.onChange = { _ in told += 1 }

        // As on a phone that was just locked.
        try allow(false)
        #expect(await paces.forget() == false)
        #expect(await paces.set(byHand: nil) == false)
        // The pace isn't the rule because of that, neither here nor on the watch.
        #expect(paces.pace.level == 1.2 && told == 0)

        try allow(true)
        #expect(await paces.forget())
        #expect(await paces.set(byHand: nil))
        #expect(paces.pace == .rule && told == 1)
        try FileManager.default.removeItem(at: folder)
    }
}
