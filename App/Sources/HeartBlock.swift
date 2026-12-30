import SwiftUI
import TrailKit

/// The heart rate during a hike, as the watch measures it right now. It is only shown, and kept nowhere. While the app isn't in front
/// there is a dash, as iOS keeps a picture of the app for switching between them.
struct HeartNow: View {
    /// Nil until the next one, when this page was away.
    let heart: HeartRate?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        PageBlock(title: "Heart rate") {
            Text("From your Apple Watch").font(.subheadline).foregroundStyle(.soft)
        } content: {
            // An old one goes away, also when nothing new comes any more.
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                let text = HeartText(phase == .active ? heart : nil, at: Date.now.timeIntervalSince1970)
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.number).font(.smallFigure).monospacedDigit().foregroundStyle(.ink)
                    Text(HeartWords.unit).font(.subheadline).foregroundStyle(.soft)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text.spoken)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("heart-now")
            }
        }
    }
}

/// The heart rate of a finished hike, read from Apple Health each time the page is shown. Until the hiker wants that it is only a
/// line that offers it, and once they have turned it off it is nothing. While the app isn't in front there is only the room for it.
struct HeartBlock: View {
    let recording: HikeRecording
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    /// Only in here, so it is gone with the page.
    @State private var found: HeartRates.Found?
    /// Apple's question is on the screen.
    @State private var isAsking = false

    /// What makes it read again.
    private struct Occasion: Hashable {
        let isOn: Bool
        let isActive: Bool
        let endedAt: Double?
    }

    var body: some View {
        let hearts = model.hearts
        VStack(alignment: .leading, spacing: 0) {
            if hearts.isOn {
                if let found { block(found) }
            } else if hearts.isOffered, recording.wasOnWatch || WatchNow.read() != .none {
                offer(hearts)
            }
        }
        .task(id: Occasion(isOn: hearts.isOn, isActive: phase == .active, endedAt: recording.endedAt)) {
            guard hearts.isOn else { return found = nil }
            guard phase == .active else { return }
            let new = await hearts.find(for: recording)
            if !Task.isCancelled { found = new }
        }
    }

    private func offer(_ hearts: HeartRates) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsList {
                ActionLine("Show heart rate", "TrailGood reads it from Apple Health, and keeps none of it.") {
                    isAsking = true
                    Task {
                        await hearts.turn(on: true)
                        isAsking = false
                    }
                }
                .disabled(isAsking)
            }
            if hearts.gotNoAnswer { SmallPrint("Apple Health has no answer from you yet. Tap again to be asked.") }
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private func block(_ found: HeartRates.Found) -> some View {
        if case .finding(.review(let review)) = found {
            let words = HeartWords(review)
            PageBlock(title: "Heart rate") {
                Text(HeartWords.unit).font(.subheadline).foregroundStyle(.soft).accessibilityHidden(true)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    Figures {
                        Figure(value: words.average, name: "average").accessibilityElement(children: .ignore)
                            .accessibilityLabel(words.averageSpoken).accessibilityAddTraits(.isStaticText)
                        Figure(value: words.highest, name: "highest").accessibilityElement(children: .ignore)
                            .accessibilityLabel(words.highestSpoken).accessibilityAddTraits(.isStaticText)
                    }
                    .environment(\.isFigureSmall, true)
                    HeartChart(review: review, words: words)
                    if let part = words.part { Text(part).font(.subheadline).foregroundStyle(.soft) }
                }
                .opacity(phase == .active ? 1 : 0).accessibilityHidden(phase != .active)
            }
        } else {
            let texts = HeartWords.instead(of: found)
            PageBlock("Heart rate") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(texts, id: \.self) { text in
                        if text == texts.first {
                            Text(text).foregroundStyle(.ink)
                        } else {
                            Text(text).font(.subheadline).foregroundStyle(.soft)
                        }
                    }
                }
            }
        }
    }
}

/// Drawn like the heights of a walk. Blue is what the hiker has behind them, as on the map: this says nothing about good or bad.
private struct HeartChart: View {
    let review: HeartReview
    let words: HeartWords
    @State private var width = 1.0

    private static let line = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
    /// Over the line, for the highest number, however large that is.
    @ScaledMetric(relativeTo: .footnote) private var top = 22.0
    private var high: Double { top + 90 }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                area.fill(.you.opacity(0.16))
                ridge.stroke(.you, style: Self.line)
                peak
            }
            .frame(height: high)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            HStack {
                Text("Start")
                Spacer()
                Text(Units.span(review.duration))
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.chart)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("heart-chart")
    }

    private var lowest: Double { review.lines.joined().map(\.beats).min() ?? review.lowest }

    private func place(_ point: HeartReview.Point) -> CGPoint {
        // One that hardly changes looks so.
        let share = (point.beats - lowest) / max(review.highest.beats - lowest, 30)
        return CGPoint(x: point.time / review.duration * width, y: high - 6 - share * (high - top - 8))
    }

    /// A line for each part that was measured, and a dot for a single minute.
    private var ridge: Path {
        Path { path in
            for line in review.lines {
                let places = line.map(place)
                path.addLines(places + (places.count == 1 ? places.map { CGPoint(x: $0.x + 0.1, y: $0.y) } : []))
            }
        }
    }

    private var area: Path {
        Path { path in
            for line in review.lines {
                let places = line.map(place)
                guard let first = places.first, let last = places.last, places.count > 1 else { continue }
                path.addLines(places)
                path.addLine(to: CGPoint(x: last.x, y: high))
                path.addLine(to: CGPoint(x: first.x, y: high))
                path.closeSubpath()
            }
        }
    }

    private var peak: some View {
        let top = place(review.highest)
        return Text(words.highest).font(.footnote.weight(.semibold)).foregroundStyle(.soft).fixedSize()
            .position(x: min(max(top.x, 14), max(width - 14, 14)), y: top.y - 4 - 0.4 * self.top)
    }
}

extension HikeRecording {
    /// The watch recorded some of it or saved its workout, so there can be a heart rate.
    fileprivate var wasOnWatch: Bool {
        isWorkoutOfWatch == true || stretches?.contains { $0.by == .watch } == true
    }
}
