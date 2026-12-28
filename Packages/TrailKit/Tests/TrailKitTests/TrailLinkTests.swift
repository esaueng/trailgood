import Foundation
import Testing

@testable import TrailKit

struct TrailLinkTests {
    @Test func comesBackAsTheSameTrail() {
        #expect(TrailLink.url("cedar-run-nature-trail").absoluteString == "https://trailgood.app/trail#cedar-run-nature-trail")
        // Ids are plain today. Others come through as well.
        for id in ["cedar-run-nature-trail", "über 50%#2", "a&b?c=d"] { #expect(TrailLink.trail(TrailLink.url(id)) == id) }
    }

    /// Nothing that a server could see or keep says which trail it is.
    @Test func theTrailIsOnlyInThePartThatIsNeverSent() throws {
        let parts = try #require(URLComponents(url: TrailLink.url("cedar-run"), resolvingAgainstBaseURL: false))
        #expect(parts.path == "/trail" && parts.query == nil && parts.user == nil && parts.fragment == "cedar-run")
    }

    @Test(arguments: [
        "https://trailgood.app/trail", "https://trailgood.app/trail#", "https://trailgood.app/#cedar-run",
        "https://trailgood.app/support#hikes", "https://trailgood.app.example.com/trail#cedar-run",
        "http://trailgood.app/trail#cedar-run", "file:///trail#cedar-run",
    ])
    func isNoneForAnythingElse(link: String) throws { #expect(TrailLink.trail(try #require(URL(string: link))) == nil) }

    @Test func otherWaysToWriteItWork() throws {
        for link in ["HTTPS://TrailGood.app/trail#cedar-run", "https://trailgood.app/trail/#cedar-run"] {
            #expect(TrailLink.trail(try #require(URL(string: link))) == "cedar-run")
        }
    }
}
