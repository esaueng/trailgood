import Darwin
import SwiftUI
import WatchKit
import XCTest

@testable import TrailGoodWatch
@testable import TrailKit

/// The full map on a real screen of the simulator, as the hiker has it.
@MainActor
final class MapOnAScreen {
    static let size = CGSize(width: 205, height: 251)
    let engine: MapEngine
    let model: WatchModel
    private let host: NSObject & _UIHostingViewable
    private let view: NSObject
    private let size: CGSize

    init(
        _ edition: Edition, at camera: MapCamera, size: CGSize = size, picked: PickedTrail? = nil,
        hiking: FullMap.Hiking? = nil
    ) throws {
        self.size = size
        model = try XCTUnwrap(ActionButton.model)
        engine = MapEngine(model.mapTrails.studio(for: edition, scale: 2), camera: camera, size: size, scale: 2)
        let screen = MapScreen(
            engine: engine, hiking: hiking, open: hiking == nil ? { _ in } : nil, close: {}, picked: picked)
        host = _makeUIHostingController(
            AnyView(
                screen.environment(model).environment(\.screen, WatchScreen(size: size))
                    .environment(\.scenePhase, .active).ignoresSafeArea()))
        host._disableSafeArea = true
        let app = try XCTUnwrap(
            (NSClassFromString("UIApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject)
        let window = try XCTUnwrap((app.value(forKey: "windows") as? [NSObject])?.first)
        view = try XCTUnwrap(host.value(forKey: "view") as? NSObject)
        view.setValue(NSValue(cgRect: CGRect(origin: .zero, size: size)), forKey: "frame")
        window.perform(NSSelectorFromString("addSubview:"), with: view)
    }

    isolated deinit { view.perform(NSSelectorFromString("removeFromSuperview")) }

    /// All that the main thread has to do for a frame, up to handing it over.
    func frame() {
        view.perform(NSSelectorFromString("setNeedsLayout"))
        view.perform(NSSelectorFromString("layoutIfNeeded"))
        (NSClassFromString("CATransaction") as? NSObject.Type)?.perform(NSSelectorFromString("flush"))
    }

    /// Until it is as sharp as it gets.
    func rest() async throws {
        for _ in 0..<400 {
            frame()
            try await Task.sleep(for: .milliseconds(25))
            if !engine.isGliding, !engine.pictures.isEmpty, engine.pictures.allSatisfy({ !$0.isRough }) { break }
        }
        for _ in 0..<20 {
            frame()
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}

/// While the map moves everything on it only moves. What is counted here took most of the time of a frame on a real watch. These
/// aren't Swift Testing suites, as those run at the same time as others that draw maps too.
@MainActor
final class MapMoveTests: XCTestCase {
    private let id = "high-country-pathway"

    private func open(isHiking: Bool, isPicked: Bool, zoom: Double = 13) async throws -> MapOnAScreen {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let read = try await edition.hike(id)
        let full = try XCTUnwrap(read)
        let closed = try XCTUnwrap(full.lines(.closed).first)
        let camera = MapCamera(middle: WorldPoint(closed[closed.count / 2]), zoom: zoom).onPixels(2)
        let whole = try XCTUnwrap(full.lines.max { $0.count < $1.count })
        var map = HikeMap(ground: MapGround(full), walked: [Array(whole.prefix(200))], ahead: full.lines)
        map.me = DrawnMap.Me(place: closed[0], facing: 30)
        let outline = try XCTUnwrap(edition.outline(id))
        return try MapOnAScreen(
            edition, at: camera, picked: isPicked ? PickedTrail([outline], of: edition) : nil,
            hiking: isHiking ? .init(map: map, edition: edition.number, start: whole[0]) : nil)
    }

    private func onlyMoves(_ map: MapOnAScreen, at line: UInt = #line) async throws {
        try await map.rest()
        _ = MapTally.take()
        func check(_ what: String) {
            let work = MapTally.take()
            XCTAssertEqual(work[.card, default: 0], 0, "The card, \(what)", line: line)
            XCTAssertEqual(work[.lines, default: 0], 0, "The lines, \(what)", line: line)
            XCTAssertEqual(work[.linesOnMain, default: 0], 0, "The lines on the main thread, \(what)", line: line)
            // Once when it begins, as there is a way back to the hiker then.
            XCTAssertLessThanOrEqual(work[.screen, default: 0], 2, "All of the screen, \(what)", line: line)
        }
        for way in 1...30 {
            map.engine.drag(by: CGSize(width: way, height: -way))
            map.frame()
            await Task.yield()
        }
        check("dragged")
        map.engine.endDrag(speed: .zero)
        try await map.rest()
        _ = MapTally.take()
        map.engine.turn(to: map.engine.zoom + 0.6)
        XCTAssertTrue(map.engine.isGliding, line: line)
        while map.engine.isGliding {
            map.engine.step()
            map.frame()
            await Task.yield()
        }
        check("closer")
        try await map.rest()
        // And then it is as sharp as it can be.
        let work = MapTally.take()
        XCTAssertGreaterThan(work[.lines, default: 0], 0, line: line)
        XCTAssertEqual(work[.linesOnMain, default: 0], 0, line: line)
        XCTAssertEqual(work[.card, default: 0], 0, line: line)
    }

    func testWithATrailPicked() async throws {
        try await onlyMoves(try await open(isHiking: false, isPicked: true))
    }

    func testDuringAHike() async throws {
        try await onlyMoves(try await open(isHiking: true, isPicked: false))
    }

    func testDuringAHikeWithATrailPicked() async throws {
        try await onlyMoves(try await open(isHiking: true, isPicked: true))
    }

    /// Farther than the strip around the screen, and there new lines come from the background.
    func testFarAway() async throws {
        let map = try await open(isHiking: true, isPicked: true)
        try await map.rest()
        _ = MapTally.take()
        for way in 1...60 {
            map.engine.drag(by: CGSize(width: way * 5, height: 0))
            map.frame()
            try await Task.sleep(for: .milliseconds(10))
        }
        for layer in [map.engine.picked, map.engine.hike] {
            let picture = try XCTUnwrap(layer.picture)
            XCTAssertLessThan(abs(picture.camera.middle.x - map.engine.camera.middle.x) * map.engine.camera.world, 200)
        }
        let work = MapTally.take()
        XCTAssertGreaterThan(work[.lines, default: 0], 0)
        XCTAssertEqual(work[.linesOnMain, default: 0], 0)
        XCTAssertEqual(work[.card, default: 0], 0)
        map.engine.endDrag(speed: .zero)
        try await map.rest()
        for layer in [map.engine.picked, map.engine.hike] {
            XCTAssertEqual(layer.picture?.camera, map.engine.camera)
        }
    }

    /// The way ahead is what a hiker opens the map for.
    func testTheHikeIsOnTheFirstFrame() async throws {
        let map = try await open(isHiking: true, isPicked: false)
        _ = MapTally.take()
        map.frame()
        XCTAssertNotNil(map.engine.hike.picture)
        XCTAssertEqual(MapTally.take()[.linesOnMain], 1)
    }
}

/// What the main thread does while the map moves. `TEST_RUNNER_MEASURE=1` prints it, for a build with `-O`.
/// It isn't a Swift Testing suite, as those run at the same time as others and can't be picked alone.
@MainActor
final class MapMoveMeasureTests: XCTestCase {
    /// Of the main thread alone, whatever else the Mac does, ms.
    private var busy: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    private func measure(_ name: String, _ map: MapOnAScreen, _ step: (MapEngine, Int) -> Void) async throws {
        try await map.rest()
        _ = MapTally.take()
        let begin = busy
        let whole = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6
        var each: [Double] = []
        for number in 0..<120 {
            let before = busy
            step(map.engine, number)
            map.frame()
            each.append(busy - before)
            try await Task.sleep(for: .milliseconds(6))
        }
        let all = (busy - begin) / 120
        let together = (Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 - whole) / 120
        let work = MapTally.take()
        each.sort()
        func ms(_ value: Double) -> String { String(format: "%.2f", value) }
        print(
            "MEASURED \(name): \(ms(all)) ms a frame, middle \(ms(each[60])), worst \(ms(each[119])), all threads \(ms(together));",
            MapTally.Work.allCases.map { "\($0) \(work[$0] ?? 0)" }.joined(separator: ", "))
    }

    private func moves(_ name: String, _ make: () throws -> MapOnAScreen) async throws {
        let dragged = try make()
        try await measure("\(name), dragged", dragged) { engine, number in
            // There and back in circles, as a finger does that looks around.
            let turn = Double(number) / 30 * .pi
            engine.drag(by: CGSize(width: 90 * sin(turn), height: 90 * (1 - cos(turn))))
        }
        let zoomed = try make()
        try await measure("\(name), zoomed", zoomed) { engine, number in
            if number.isMultiple(of: 6) {
                engine.turn(to: engine.zoom + (number / 30).isMultiple(of: 2).sign * 0.12)
            }
            engine.step()
        }
    }

    func testEachFrame() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MEASURE"] == nil, "Only for whoever wants to know")
        let edition = try await Library.inTheApp().open(isHiking: false)
        func points(_ hike: Hike) -> Int { hike.lines.reduce(0) { $0 + $1.count } }
        let long = try XCTUnwrap(
            edition.hikes.filter { $0.access.status != .closed }.max { points($0) < points($1) }
        ).id
        for (id, zoom) in [(long, 11.5), (long, 13.5), ("high-country-pathway", 12.5)] {
            let hike = try XCTUnwrap(edition.outline(id))
            let read = try await edition.hike(id)
            let full = try XCTUnwrap(read)
            let line = try XCTUnwrap(full.lines(.closed).first ?? full.lines.max { $0.count < $1.count })
            do {
                let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: zoom)
                let name = "\(hike.id) (\(points(full))) at \(zoom)"
                try await moves("nothing, \(name)") { try MapOnAScreen(edition, at: camera) }
                try await moves("picked, \(name)") {
                    try MapOnAScreen(edition, at: camera, picked: PickedTrail([hike], of: edition))
                }
                try await moves("hike, \(name)") {
                    let whole = full.lines.max { $0.count < $1.count } ?? line
                    var map = HikeMap(
                        ground: MapGround(full), walked: [Array(whole.prefix(whole.count / 2))], ahead: full.lines)
                    map.me = DrawnMap.Me(place: whole[whole.count / 2], facing: 30)
                    return try MapOnAScreen(
                        edition, at: camera, hiking: .init(map: map, edition: edition.number, start: whole[0]))
                }
            }
        }
    }
}

extension Bool {
    fileprivate var sign: Double { self ? 1 : -1 }
}

extension MapOnAScreen {
    /// As it is on the screen.
    func picture() throws -> UIImage {
        UIGraphicsBeginImageContextWithOptions(size, true, 2)
        defer { UIGraphicsEndImageContext() }
        let draw = NSSelectorFromString("drawViewHierarchyInRect:afterScreenUpdates:")
        typealias Draw = @convention(c) (NSObject, Selector, CGRect, Bool) -> Bool
        let isDrawn = unsafeBitCast(view.method(for: draw), to: Draw.self)(
            view, draw, CGRect(origin: .zero, size: size), true)
        XCTAssertTrue(isDrawn)
        return try XCTUnwrap(UIGraphicsGetImageFromCurrentImageContext())
    }
}

/// To look at: `TEST_RUNNER_SHOTS=<folder>`. At rest, and in the middle of a move.
@MainActor
final class MapMovePictures: XCTestCase {
    func testPictures() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { throw XCTSkip("Nobody looks") }
        let size = WKInterfaceDevice.current().screenBounds.size
        let edition = try await Library.inTheApp().open(isHiking: false)
        func save(_ map: MapOnAScreen, _ name: String) throws {
            let file = URL(filePath: folder).appending(path: "\(name)-\(Int(size.width)).png")
            try XCTUnwrap(try map.picture().pngData()).write(to: file)
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for id in ["high-country-pathway", "highland-state-recreation-area-trails"] {
            let read = try await edition.hike(id)
            let full = try XCTUnwrap(read)
            let line = try XCTUnwrap(full.lines(.closed).first ?? full.lines.max { $0.count < $1.count })
            let whole = try XCTUnwrap(full.lines.max { $0.count < $1.count })
            for zoom in [9.5, 11.5, 13, 14.5] {
                let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: zoom).onPixels(2)
                var map = HikeMap(
                    ground: MapGround(full), walked: [Array(whole.prefix(whole.count / 2))], ahead: full.lines)
                map.me = DrawnMap.Me(place: line[line.count / 3], facing: 30)
                let hiking = FullMap.Hiking(map: map, edition: edition.number, start: whole[0])
                let outline = try XCTUnwrap(edition.outline(id))
                for (kind, make) in [
                    (
                        "picked",
                        {
                            try MapOnAScreen(
                                edition, at: camera, size: size, picked: PickedTrail([outline], of: edition))
                        }
                    ),
                    ("hike", { try MapOnAScreen(edition, at: camera, size: size, hiking: hiking) }),
                ] as [(String, () throws -> MapOnAScreen)] {
                    let screen = try make()
                    try await screen.rest()
                    let name = "\(id.prefix(8))-\(kind)-\(zoom)"
                    try save(screen, "\(name)-rest")
                    guard zoom == 13 else { continue }
                    for way in 1...12 {
                        screen.engine.drag(by: CGSize(width: Double(way) * -5, height: Double(way) * 3))
                        screen.frame()
                    }
                    try save(screen, "\(name)-dragged")
                    screen.engine.endDrag(speed: .zero)
                    try await screen.rest()
                    screen.engine.turn(to: 13.6)
                    while screen.engine.isGliding, screen.engine.camera.zoom < 13.4 {
                        screen.engine.step()
                        screen.frame()
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    try save(screen, "\(name)-zoomed")
                }
            }
        }
    }
}
