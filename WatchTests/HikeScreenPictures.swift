import SwiftUI
import Testing

@testable import TrailGoodWatch

/// The pictures of the hike screens in the iPhone's Settings, made of the real ones. After a change to how those look they have to be
/// taken out of the results of this test again, and go to `App/Resources/Assets.xcassets`.
@MainActor
struct HikeScreenPictures {
    @Test(arguments: HikeScreen.allCases) func picture(of look: HikeScreen) async throws {
        let screen = WatchScreen(size: CGSize(width: 208, height: 248))
        let face = SampleFace(try #require(await SampleFace.walk())).face(isDimmed: false)
        let ten = try #require(
            Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 10, minute: 9)))
        let renderer = ImageRenderer(
            content: SmallLook(look: look, face: face, scale: 1, isInSight: true, time: ten)
                .environment(\.screen, screen).environment(\.colorScheme, .dark))
        renderer.scale = 1.5
        let image = try #require(renderer.uiImage)
        #expect(image.size == screen.size)
        Attachment.record(try #require(image.pngData()), named: "look-\(look.rawValue).png")
    }
}
