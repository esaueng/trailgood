import SwiftUI
import Testing

@testable import TrailGoodWatch

/// The buttons before a hike, on all sizes of the watch.
@MainActor
struct FirstViewTests {
    private nonisolated static let screens = [
        (162.0, 197.0), (176, 215), (187, 223), (184, 224), (198, 242), (208, 248), (205, 251), (211, 257),
    ].map { WatchScreen(size: CGSize(width: $0.0, height: $0.1)) }

    /// They are on one line, as in the smallest size they may get they have room. With less they would be cut off.
    @Test(arguments: Self.screens) func theWordsOfTheButtonHaveRoom(screen: WatchScreen) throws {
        for (words, font) in [
            (PermissionQuestion.allows, Font.button), (NearYouQuestion.nearest, NearYouQuestion.font(on: screen)),
        ] {
            let text = Text(words).font(font).lineLimit(1).fixedSize().dynamicTypeSize(.xSmall)
            let wide = try #require(ImageRenderer(content: text).cgImage).width
            #expect(Double(wide) <= screen.firstRoom, "\(words)")
        }
    }

    @Test(arguments: Self.screens) func noRoundCornerCutsIntoTheButton(screen: WatchScreen) {
        let own = min(25, screen.startHeight / 2)
        for (side, bottom) in [(6 + screen.firstSide, screen.firstBottom), (screen.side(ofButtonAbove: 5), 5)] {
            let (left, up) = (max(screen.corner - side - own, 0), max(screen.corner - bottom - own, 0))
            #expect(hypot(left, up) + own <= screen.corner + 0.01)
        }
    }
}
