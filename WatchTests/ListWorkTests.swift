import SwiftUI
import WatchKit
import XCTest

@testable import TrailGoodWatch
@testable import TrailKit

/// What the first list does when something changes, counted: a list that is made again and again stands still under the finger. In
/// XCTest, so that no other test uses the window at the same time.
@MainActor
final class ListWorkTests: XCTestCase {
    private static let size = CGSize(width: 205, height: 251)
    private let tally = ListTally()
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    /// All that the app shows, in a window of the simulator.
    private func shown(_ model: WatchModel) throws -> NSObject {
        let host = _makeUIHostingController(
            AnyView(
                RootView().environment(model).environment(\.scenePhase, .inactive).environment(\.tally, tally)))
        let app = try XCTUnwrap(
            (NSClassFromString("UIApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject)
        let window = try XCTUnwrap((app.value(forKey: "windows") as? [NSObject])?.first)
        let view = try XCTUnwrap(host.value(forKey: "view") as? NSObject)
        view.setValue(NSValue(cgRect: CGRect(origin: .zero, size: Self.size)), forKey: "frame")
        window.perform(NSSelectorFromString("addSubview:"), with: view)
        addTeardownBlock { @MainActor in
            view.perform(NSSelectorFromString("removeFromSuperview"))
            _ = host
        }
        return view
    }

    /// Until the trails are sorted from `place`, and then as long as the list may take to be made once too often.
    private func rest(_ view: NSObject, _ model: WatchModel, at place: Coordinate) async throws {
        func layOut() async throws {
            view.perform(NSSelectorFromString("setNeedsLayout"))
            view.perform(NSSelectorFromString("layoutIfNeeded"))
            try await Task.sleep(for: .milliseconds(25))
        }
        for _ in 0..<400 where model.nearby.place != place { try await layOut() }
        XCTAssertEqual(model.nearby.place, place)
        for _ in 0..<20 { try await layOut() }
    }

    /// Each minute the watch finds out where the hiker is. The distances follow, and that takes one look at the list.
    func testANewPlaceMakesTheListOnce() async throws {
        let before = UserDefaults.standard.object(forKey: "withoutFirstSteps")
        UserDefaults.standard.set(true, forKey: "withoutFirstSteps")
        defer { UserDefaults.standard.set(before, forKey: "withoutFirstSteps") }
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WatchModel(
            root: root.appending(path: "Hikes"), library: .inTheApp(root: root.appending(path: "Trails")),
            own: OwnListStore(root: root.appending(path: "Own")), wire: NoPhone())
        await model.open()
        let start = Coordinate(latitude: 42.34, longitude: -83.05)
        model.whereabouts.take(start, at: .now, accuracy: 10)
        let view = try shown(model)
        try await rest(view, model, at: start)
        for step in 1...4 {
            _ = tally.take()
            let place = Coordinate(latitude: start.latitude + 0.0003 * Double(step), longitude: start.longitude)
            model.whereabouts.take(place, at: .now, accuracy: 10)
            try await rest(view, model, at: place)
            let work = tally.take()
            XCTAssertEqual(work[.list], 1, "Step \(step)")
            // No row is laid out to find its size. Only the words of the start button may be, now and then: SwiftUI takes what it does
            // for something new.
            XCTAssertLessThanOrEqual(work[.tries] ?? 0, 1, "Step \(step)")
        }
        // Whoever stands still changes nothing.
        let last = try XCTUnwrap(model.whereabouts.place)
        model.whereabouts.take(last, at: .now, accuracy: 5)
        try await rest(view, model, at: last)
        XCTAssertEqual(tally.take(), [:])
    }
}
