import SwiftUI
import UIKit

/// How high the sheet is. Only what moves with it reads `height`, as that changes with every frame of a drag.
///
/// It is our own sheet and not Apple's with detents. Ours has to come up from behind the bar, twice as fast as the finger
/// until it has caught up, and the bar, the scale and the credit have to move with it. It is always there, so it may not
/// cover the bar or take VoiceOver away from the map, and questions and the screen of a hike open over it. Apple's sheet is
/// a presentation: the bar would be under it, nothing outside can follow it frame by frame, and it changes its corners and
/// margins with its height. What Apple's gives for free is done here: the handle is adjustable with VoiceOver, the content
/// gets only the room in sight while VoiceOver is on, the keyboard moves nothing, and large text opens it tall.
@MainActor @Observable
final class SheetModel {
    enum Stop: Int, CaseIterable, Comparable {
        case low, half, tall
        static func < (a: Stop, b: Stop) -> Bool { a.rawValue < b.rawValue }
    }

    /// Points from the bottom of the screen. At a `low` of 0 only the bar is in sight.
    struct Heights: Equatable {
        var low = 0.0
        var half = 0.0
        var tall = 0.0

        subscript(stop: Stop) -> Double {
            switch stop {
            case .low: low
            case .half: half
            case .tall: tall
            }
        }
    }

    private(set) var stop = Stop.low
    /// Where it is, also in the middle of a movement, so that a finger can catch it there.
    private(set) var height = 0.0
    private(set) var heights = Heights()
    private(set) var isDragged = false
    @ObservationIgnored private var glide: Glide?
    @ObservationIgnored var isCalm = false
    /// The keyboard is there, over the lower half.
    @ObservationIgnored var isTyping = false
    /// With the largest text half a sheet has room for a few words only.
    @ObservationIgnored var opensTall = false
    var opening: Stop { opensTall ? .tall : .half }
    @ObservationIgnored private var draggedAt = Date.distantPast
    /// The finger that is lifted now has moved the sheet, and has tapped nothing.
    var wasJustDragged: Bool { isDragged || draggedAt.timeIntervalSinceNow > -0.15 }
    /// It has a new height to come to rest at, after a drag too.
    @ObservationIgnored var onSettle: () -> Void = {}
    @ObservationIgnored private var start = 0.0

    /// With less than this, points a second, a finger only lets go.
    private static let flick = 350.0

    func use(_ heights: Heights) {
        guard heights != self.heights else { return }
        let isFirst = self.heights.tall == 0
        self.heights = heights
        guard !isDragged else { return }
        if isFirst { height = heights[stop] } else { settle(at: stop) }
    }

    func settle(at stop: Stop, speed: Double = 0) {
        self.stop = stop
        isDragged = false
        glide?.stop()
        glide = nil
        let goal = heights[stop]
        if isCalm {
            height = goal
        } else if height != goal {
            glide = Glide(from: height, to: goal, speed: speed) { [weak self] in self?.height = $0 }
        }
        onSettle()
    }

    // MARK: Under a finger

    func beginDrag() {
        glide?.stop()
        (isDragged, start, glide) = (true, height, nil)
    }

    /// - Parameter up: How far the finger has gone up, points.
    func drag(by up: Double, fromBar: Bool) {
        // From behind the bar it comes twice as fast, until its edge is under the finger.
        let new = start + (fromBar && start == 0 ? min(up * 2, up + Bar.reach) : up)
        // Beyond both ends it follows only a little.
        if new > heights.tall {
            height = heights.tall + (new - heights.tall) * 0.2
        } else {
            height = new < heights.low ? max(heights.low + (new - heights.low) * 0.2, 0) : new
        }
    }

    /// - Parameter speed: Up, points a second.
    func endDrag(speed: Double) {
        draggedAt = .now
        let stops = Stop.allCases
        let next: Stop
        if speed > Self.flick {
            next = stops.first { heights[$0] > height } ?? .tall
        } else if speed < -Self.flick {
            next = stops.last { heights[$0] < height } ?? .low
        } else {
            next = stops.min { abs(heights[$0] - height) < abs(heights[$1] - height) } ?? .low
        }
        settle(at: next, speed: speed)
    }
}

/// Moves the sheet to where it comes to rest: a spring without a bounce, which begins as fast as the finger was.
///
/// By itself and not with an animation of SwiftUI, as the sheet, the buttons on it and the scale over it have to be at the
/// same height in every frame, and a finger has to know that height to catch it. An animation that begins in the moment a
/// finger lets go also sometimes stayed where it began.
@MainActor
private final class Glide {
    /// How soon it is there, 1/s: after a third of a second nothing is left to see.
    private static let hurry = 2 * Double.pi / 0.36

    private let goal: Double
    private let move: (Double) -> Void
    private var away: Double
    /// Points a second.
    private var speed: Double
    private var link: CADisplayLink?
    private var last: CFTimeInterval?

    init(from start: Double, to goal: Double, speed: Double, move: @escaping (Double) -> Void) {
        (self.goal, self.move, away) = (goal, move, start - goal)
        // A finger that threw it the other way has let it go, and one that was very fast would send it past its goal.
        let isOnItsWay = speed * away < 0
        self.speed = isOnItsWay ? max(-abs(away) * Self.hurry, min(speed, abs(away) * Self.hurry)) : 0
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        // After a hitch it goes on from where it was, instead of jumping.
        let time = min(link.targetTimestamp - (last ?? link.timestamp), 1.0 / 30)
        last = link.targetTimestamp
        let pull = speed + Self.hurry * away
        let rest = exp(-Self.hurry * time)
        (away, speed) = ((away + pull * time) * rest, (speed - Self.hurry * pull * time) * rest)
        if abs(away) < 0.3 {
            stop()
            move(goal)
        } else {
            move(goal + away)
        }
    }

    /// The display holds on to it until then.
    func stop() {
        link?.invalidate()
        link = nil
    }
}

/// The finger on the sheet or on the bar. While the sheet isn't at its tallest it takes every drag up or down, and at its
/// tallest it leaves them to the content until that is back at its top. In UIKit, as SwiftUI can't hand one drag over from
/// one to the other.
struct SheetDrag: UIGestureRecognizerRepresentable {
    let sheet: SheetModel
    var fromBar = false

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(sheet) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.moved(pan, fromBar: fromBar)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let sheet: SheetModel
        private weak var scroll: UIScrollView?
        private var watching: NSKeyValueObservation?
        /// The sheet moves now, and not its content.
        private var hasSheet = false
        /// Where the finger was when the sheet took over.
        private var from = 0.0

        init(_ sheet: SheetModel) { self.sheet = sheet }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: nil)
            // Sideways is for the filters and the elevation.
            return abs(speed.y) > abs(speed.x)
        }

        func gestureRecognizer(
            _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return false }
            if scroll.contentSize.width <= scroll.bounds.width + 1 { self.scroll = scroll }
            return true
        }

        private func top(of scroll: UIScrollView) -> Double { -scroll.adjustedContentInset.top }

        func moved(_ pan: UIPanGestureRecognizer, fromBar: Bool) {
            let y = pan.translation(in: nil).y
            switch pan.state {
            case .began:
                hasSheet = false
                if sheet.stop != .tall || scroll == nil || fromBar { take(at: y) }
                follow(y, speed: pan.velocity(in: nil).y, fromBar: fromBar)
            case .changed: follow(y, speed: pan.velocity(in: nil).y, fromBar: fromBar)
            case .ended, .cancelled, .failed:
                if hasSheet { sheet.endDrag(speed: pan.state == .ended ? -pan.velocity(in: nil).y : 0) }
                hasSheet = false
                // The content would glide on by itself.
                if watching != nil, let scroll { scroll.setContentOffset(scroll.contentOffset, animated: false) }
                (watching, scroll) = (nil, nil)
            default: break
            }
        }

        private func take(at y: Double) {
            (hasSheet, from) = (true, y)
            sheet.beginDrag()
            guard let scroll else { return }
            // UIKit scrolls it with the same finger, so it is put back in the same moment, before anything is drawn.
            let rest = CGPoint(x: scroll.contentOffset.x, y: max(scroll.contentOffset.y, top(of: scroll)))
            watching = scroll.observe(\.contentOffset) { scroll, _ in
                MainActor.assumeIsolated { if scroll.contentOffset != rest { scroll.contentOffset = rest } }
            }
        }

        private func follow(_ y: Double, speed: Double, fromBar: Bool) {
            if hasSheet {
                let up = from - y
                if let scroll, sheet.height >= sheet.heights.tall - 0.5, speed < 0,
                    scroll.contentSize.height > scroll.bounds.height
                {
                    // As high as it goes: from here the same finger scrolls. How far it has gone stays as it is: UIKit scrolls
                    // by what is new, and would take a zero for a long way back.
                    (hasSheet, watching) = (false, nil)
                    sheet.settle(at: .tall)
                } else {
                    sheet.drag(by: up, fromBar: fromBar)
                }
            } else if let scroll, speed > 0, scroll.contentOffset.y <= top(of: scroll) {
                take(at: y)
            }
        }
    }
}

/// The handle on top of the sheet, which also works without dragging.
struct SheetHandle: View {
    let sheet: SheetModel

    var body: some View {
        Button {
            sheet.settle(at: sheet.stop == .low ? .half : sheet.stop == .half ? .tall : .low)
        } label: {
            Capsule().fill(.rule).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity).frame(height: 20)
                .contentShape(Reach(up: sheet.stop == .tall ? 0 : 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Height of the sheet")
        .accessibilityValue(sheet.stop == .low ? "Low" : sheet.stop == .half ? "Half" : "Tall")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            if let next = SheetModel.Stop(rawValue: sheet.stop.rawValue + step) { sheet.settle(at: next) }
        }
        .accessibilityIdentifier("sheet-handle")
    }

    /// Easier to hit than it looks. At its tallest not above the sheet, where a pull can be meant for iOS.
    private struct Reach: Shape {
        let up: Double

        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY - up, width: rect.width, height: rect.height + up + 12))
        }
    }
}
