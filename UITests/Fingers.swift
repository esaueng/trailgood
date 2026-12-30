import XCTest

/// Moves fingers as told. `XCUIElement.pinch` never turns a little on the way, as every hand does. This asks XCTest for what
/// it uses itself, by names that are in no header, so it can only ever be in a test.
@MainActor
enum Fingers {
    typealias Way = [(at: Double, x: Double, y: Double)]

    static func move(_ fingers: [Way], for test: XCTestCase) {
        let record =
            (NSClassFromString("XCSynthesizedEventRecord") as! NSObject.Type)
            .perform(NSSelectorFromString("alloc")).takeUnretainedValue()
            .perform(NSSelectorFromString("initWithName:"), with: "fingers").takeUnretainedValue() as! NSObject
        for way in fingers {
            let made =
                (NSClassFromString("XCPointerEventPath") as! NSObject.Type)
                .perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
            typealias Begin = @convention(c) (NSObject, Selector, CGPoint, Double) -> NSObject
            typealias Move = @convention(c) (NSObject, Selector, CGPoint, Double) -> Void
            typealias Lift = @convention(c) (NSObject, Selector, Double) -> Void
            let begin = NSSelectorFromString("initForTouchAtPoint:offset:")
            let path = unsafeBitCast(made.method(for: begin), to: Begin.self)(
                made, begin, CGPoint(x: way[0].x, y: way[0].y), way[0].at)
            let move = NSSelectorFromString("moveToPoint:atOffset:")
            for step in way.dropFirst() {
                unsafeBitCast(path.method(for: move), to: Move.self)(path, move, CGPoint(x: step.x, y: step.y), step.at)
            }
            let lift = NSSelectorFromString("liftUpAtOffset:")
            unsafeBitCast(path.method(for: lift), to: Lift.self)(path, lift, way.last!.at + 0.001)
            record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        }
        let done = test.expectation(description: "moved")
        let synthesizer =
            XCUIDevice.shared.perform(NSSelectorFromString("eventSynthesizer")).takeUnretainedValue() as! NSObject
        let send = NSSelectorFromString("synthesizeEvent:completion:")
        typealias Send =
            @convention(c) (NSObject, Selector, NSObject, @escaping @convention(block) (Bool, NSError?) -> Void) -> Void
        unsafeBitCast(synthesizer.method(for: send), to: Send.self)(synthesizer, send, record) { _, _ in done.fulfill()
        }
        test.wait(for: [done], timeout: 20)
    }

    /// Two fingers around a place: how far apart and how much turned (degrees) at the beginning and the end.
    /// - Parameter rests: So long they lie still before they lift, s. Then the map doesn't go on by itself.
    static func pinch(
        at place: CGPoint, toward: CGPoint? = nil, from: Double, to end: Double, turn: Double = 0, start: Double = 60,
        takes: Double = 0.25, rests: Double = 0
    ) -> [Way] {
        var one = Way(), two = Way()
        let steps = max(Int(takes * 60), 2)
        for step in 0...steps {
            let part = Double(step) / Double(steps)
            let far = from * pow(end / from, part) / 2
            let angle = (start + turn * part) * .pi / 180
            let x = place.x + ((toward ?? place).x - place.x) * part,
                y = place.y + ((toward ?? place).y - place.y) * part
            one.append((part * takes, x + cos(angle) * far, y - sin(angle) * far))
            two.append((part * takes, x - cos(angle) * far, y + sin(angle) * far))
        }
        guard rests > 0 else { return [one, two] }
        return [one, two].map { way in
            let end = way.last!
            // A finger that doesn't move at all is told of only once.
            return way
                + (1...Int(rests * 30)).map {
                    (end.at + Double($0) / 30, end.x + ($0.isMultiple(of: 2) ? 0.1 : 0), end.y)
                }
        }
    }

    static func flick(from: CGPoint, to: CGPoint, takes: Double = 0.12) -> [Way] {
        let steps = max(Int(takes * 60), 2)
        return [
            (0...steps).map {
                let part = Double($0) / Double(steps)
                return (part * takes, from.x + (to.x - from.x) * part, from.y + (to.y - from.y) * part)
            }
        ]
    }
}
