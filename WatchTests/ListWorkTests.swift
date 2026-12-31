import SwiftUI
import WatchKit
import XCTest

@testable import TrailGoodWatch
@testable import TrailKit

/// What the first list does when something changes, counted: a list that is made again and again stands still under the finger. In
/// XCTest, as nothing else may count at the same time.
@MainActor
final class ListWorkTests: XCTestCase {
    private static let size = CGSize(width: 205, height: 251)
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    /// All that the app shows, in a window of the simulator.
    private func shown(_ model: WatchModel) throws -> NSObject {
        let host = _makeUIHostingController(AnyView(RootView().environment(model).environment(\.scenePhase, .inactive)))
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

    private func rest(_ view: NSObject) async throws {
        for _ in 0..<20 {
            view.perform(NSSelectorFromString("setNeedsLayout"))
            view.perform(NSSelectorFromString("layoutIfNeeded"))
            try await Task.sleep(for: .milliseconds(25))
        }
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
        try await rest(view)
        XCTAssertEqual(model.nearby.place, start)
        for step in 1...4 {
            _ = ListTally.take()
            let place = Coordinate(latitude: start.latitude + 0.0003 * Double(step), longitude: start.longitude)
            model.whereabouts.take(place, at: .now, accuracy: 10)
            try await rest(view)
            XCTAssertEqual(model.nearby.place, place)
            let work = ListTally.take()
            XCTAssertEqual(work[.list], 1, "Step \(step)")
            XCTAssertNil(work[.tries], "Step \(step)")
        }
        // Whoever stands still changes nothing.
        model.whereabouts.take(try XCTUnwrap(model.whereabouts.place), at: .now, accuracy: 5)
        try await rest(view)
        XCTAssertEqual(ListTally.take(), [:])
    }
}
