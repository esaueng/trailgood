import SwiftUI
import TrailKit
import UIKit

/// The heights along the walk, where all of them are known. A finger along it shows the height and how far that is, and
/// `spot` shows where on the map.
struct ElevationBlock: View {
    let hike: Hike
    @Binding var spot: Coordinate?
    @State private var known: Known?

    /// What takes a moment to find out.
    private struct Known {
        let profile: ElevationProfile
        let course: RouteCourse
        let points: [ElevationProfile.Point]
    }

    var body: some View {
        // Not a group: without anything in it that would never begin to look.
        VStack(spacing: 0) {
            if let known {
                PageBlock(title: "Elevation") {
                    Text("\(height(known.profile.lowest.height)) to \(height(known.profile.highest.height))")
                        .font(.subheadline).foregroundStyle(.soft)
                } content: {
                    ElevationChart(profile: known.profile, points: known.points, total: known.course.total) { at in
                        spot = at.map(known.course.place)
                    }
                }
            }
        }
        .task(id: hike) { known = await Self.known(of: hike) }
    }

    @concurrent
    private static func known(of hike: Hike) async -> Known? {
        guard hike.heights != nil, let course = hike.course, let profile = hike.elevation(along: course) else {
            return nil
        }
        return Known(profile: profile, course: course, points: profile.points(160))
    }
}

/// The same during a hike: where the hiker is on it, and how much there still is to go up.
struct HikeElevation: View {
    /// As they walk it, from where they joined it.
    let profile: ElevationProfile
    /// m along it
    let here: Double
    /// As the page says it, m.
    let total: Double
    /// m. Nil when nobody knows.
    let climbLeft: Double?
    /// They stay the same from step to step.
    @State private var points: [ElevationProfile.Point] = []

    var body: some View {
        PageBlock(title: "Elevation") {
            if let climbLeft {
                Text("\(Units.height(climbLeft)) still to go up").font(.subheadline).foregroundStyle(.soft)
            }
        } content: {
            ElevationChart(profile: profile, points: points, total: total, here: here) { _ in }
        }
        .onChange(of: profile, initial: true) { points = profile.points(160) }
    }
}

/// Heights are estimates, so to 10 ft.
private func height(_ metres: Double) -> String { Units.height(feet: (metres * 3.28084 / 10).rounded() * 10) }

private struct ElevationChart: View {
    let profile: ElevationProfile
    let points: [ElevationProfile.Point]
    /// As the page says it, m.
    let total: Double
    /// Where the hiker is during a hike, m along the walk.
    var here: Double?
    /// Where the finger is, m along the walk, or nil when it is lifted.
    let slide: (Double?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var at: Double?
    @State private var drawn = 0.0
    @State private var width = 1.0
    /// Where VoiceOver has got to, in tenths of the way.
    @State private var tenth = 0

    private static let line = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)

    /// Over the line, for the name of the highest place.
    private static let top = 22.0
    private static let high = 112.0

    var body: some View {
        VStack(spacing: 4) {
            chart
            HStack {
                Text("Start, \(height(profile.height(at: 0)))")
                Spacer()
                Text(Units.long(total))
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(.soft)
        }
        // Nothing draws itself during a hike.
        .onAppear { withAnimation(reduceMotion || here != nil ? nil : .easeOut(duration: 0.4)) { drawn = 1 } }
        .onDisappear { slide(nil) }
        .sensoryFeedback(.selection, trigger: at.map { Int($0 / profile.length * 40) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityValue(
            at.map(words) ?? here.map { "You’re at about \(height(profile.height(at: $0))), after \(far($0))" } ?? ""
        )
        .accessibilityAdjustableAction { direction in
            tenth = min(max(tenth + (direction == .increment ? 1 : -1), 0), 10)
            move(to: Double(tenth) / 10 * profile.length)
        }
        .accessibilityIdentifier("elevation")
    }

    private var chart: some View {
        ZStack(alignment: .topLeading) {
            area.fill(.go.opacity(0.16))
            ridge.trim(from: 0, to: drawn).stroke(.go, style: Self.line)
            if let here { walked(to: here) }
            if let at { finger(at) } else { peak }
        }
        .frame(height: Self.high)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .contentShape(.rect)
        .gesture(SideDrag { x in move(to: x.map { min(max($0 / width, 0), 1) * profile.length }) })
    }

    private var words: String {
        let (start, top) = (height(profile.height(at: 0)), height(profile.highest.height))
        return "Elevation. Starts at about \(start). The highest place is about \(top), after "
            + "\(far(profile.highest.distance))."
    }

    private func words(at: Double) -> String { "About \(height(profile.height(at: at))), after \(far(at))" }

    private func move(to new: Double?) {
        at = new
        slide(new)
    }

    /// Along the walk as the page measures it.
    private func far(_ distance: Double) -> String { Units.long(distance / profile.length * total) }

    private func place(_ point: ElevationProfile.Point) -> CGPoint { place(point.distance, height: point.height) }

    private func place(_ distance: Double, height: Double) -> CGPoint {
        // A walk that is nearly level looks so: less than 30 m from top to bottom isn't stretched any further.
        let span = max(profile.highest.height - profile.lowest.height, 30)
        let share = (height - profile.lowest.height) / span
        return CGPoint(x: distance / profile.length * width, y: Self.high - 6 - share * (Self.high - Self.top - 8))
    }

    private var ridge: Path {
        Path { path in path.addLines(points.map(place)) }
    }

    private var area: Path {
        Path { path in
            path.addLines(points.map(place))
            path.addLine(to: CGPoint(x: width, y: Self.high))
            path.addLine(to: CGPoint(x: 0, y: Self.high))
            path.closeSubpath()
        }
    }

    /// What the hiker has behind them is blue, as on the map.
    private func walked(to here: Double) -> some View {
        let you = place(here, height: profile.height(at: here))
        return ZStack(alignment: .topLeading) {
            Path { path in path.addLines(points.prefix { $0.distance < here }.map(place) + [you]) }
                .stroke(.you, style: Self.line)
            Circle().fill(Color(uiColor: MapLook.blue)).overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                .frame(width: 15, height: 15).position(you)
        }
    }

    private var peak: some View {
        let top = place(profile.highest)
        return Text(height(profile.highest.height)).font(.footnote.weight(.semibold)).foregroundStyle(.soft).fixedSize()
            .position(x: min(max(top.x, 26), max(width - 26, 26)), y: max(top.y - 12, 6))
    }

    private func finger(_ at: Double) -> some View {
        let here = place(at, height: profile.height(at: at))
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: here.x, y: Self.top))
                path.addLine(to: CGPoint(x: here.x, y: Self.high))
            }
            .stroke(.ink.opacity(0.4), lineWidth: 1)
            Circle().fill(.paper).overlay { Circle().strokeBorder(.go, lineWidth: 4) }.frame(width: 16, height: 16)
                .position(here)
            Text("\(height(profile.height(at: at))), \(far(at))")
                .font(.custom("NationalPark-Bold", size: 14, relativeTo: .footnote)).monospacedDigit()
                .foregroundStyle(.paper).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 4).background(.ink, in: .rect(cornerRadius: 9))
                .position(x: min(max(here.x, 62), max(width - 62, 62)), y: 4)
        }
    }
}

/// A finger that goes sideways. One that goes up or down moves the sheet or the page.
private struct SideDrag: UIGestureRecognizerRepresentable {
    /// Points from the left, or nil once the finger is lifted.
    let moved: (Double?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: moved(context.converter.localLocation.x)
        default: moved(nil)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let speed = (gesture as? UIPanGestureRecognizer)?.velocity(in: nil) else { return false }
            return abs(speed.x) > abs(speed.y)
        }
    }
}
