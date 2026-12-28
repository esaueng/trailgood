import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// A hike that is over: where the hiker walked on the map, and on the sheet how far, how long, how much up, how fast mile by
/// mile and what the app has learned from it. The same page right after the hike and for a saved one.
struct SavedHikeView: View {
    let recording: HikeRecording
    /// Nil when the trails could not be opened. The hike doesn't need them.
    let edition: Edition?
    /// The hike has just ended.
    var isNew = false
    @Environment(AppModel.self) private var model
    @State private var asksToDelete = false
    @State private var walked: [[Coordinate]]?
    /// All of the hike, a moment after its outline.
    @State private var full: Hike?
    @State private var looked: Looked?
    @State private var lesson: PaceLesson?

    /// Nil inside when the recording can't be read.
    private struct Looked { var review: HikeReview? }

    var body: some View {
        let hike = full ?? edition?.outline(recording.hikeID)
        let walked = walked ?? model.knownLines(of: recording) ?? []
        SheetPage {
            if isNew { SavedTitle(name: recording.hikeName) } else { title }
            figures.padding(.top, 12).padding(.bottom, 14)
        } content: {
            if let review = looked?.review, let pace = review.pace, !review.parts.isEmpty { paces(review, pace) }
            if let lesson { learned(lesson) }
            if let climb = looked?.review?.climb {
                Text(
                    climb.source == .trails
                        ? "How much it went up is from the heights of the trails."
                        : "How much it went up is from GPS."
                )
                .font(.subheadline).foregroundStyle(.soft).padding(.bottom, 14)
            }
            SendLine(recording: recording)
        } buttons: {
            if isNew {
                Button("Done", action: done).buttonStyle(.main)
            } else {
                Button("Delete this hike") { asksToDelete = true }.buttonStyle(QuietButton(color: .stop))
            }
        }
        .onMap(
            MapScene(
                trails: .init(without: Set([hike?.id].compactMap(\.self))),
                walk: MapScene.Walk(hike: hike, walked: walked, isOver: true), label: "Map of where you walked"),
            MapArea(around: walked.joined()).map(MapCamera.around) ?? .free
        )
        .task { self.walked = await model.lines(of: recording) }
        .task { full = try? await edition?.hike(recording.hikeID) }
        // The parts are miles or kilometers.
        .task(id: Units.isMetric) { looked = Looked(review: await model.review(of: recording)) }
        .task { lesson = await model.paces.lesson(of: recording.id) }
        .sheet(isPresented: $asksToDelete) {
            let isOfWatch = recording.isWorkoutOfWatch == true
            // What the watch saved may be out of reach here, and is for sure while TrailGood may not add anything.
            let canTry = recording.healthWorkout != nil && (!isOfWatch || model.health.access == .allowed)
            AskSheet(
                title: "Delete this hike?",
                texts: ["\(recording.hikeName), \(Units.long(recording.distance ?? 0)). You can’t undo this."]
                    + (recording.healthWorkout == nil
                        ? []
                        : [
                            !isOfWatch
                                ? "It was also saved to Apple Health. Remove it there too?"
                                : canTry
                                    ? "Your Apple Watch also saved it to Apple Health. Remove it there too? If that doesn’t work from your iPhone, TrailGood tells you."
                                    : "Your Apple Watch also saved it to Apple Health, where it stays. You can delete it in the Health app."
                        ]) + [model.sending.textBeforeDeleting([recording])].compactMap(\.self)
            ) {
                if canTry {
                    Button("Delete here and in Apple Health") {
                        asksToDelete = false
                        Task { if await model.deleteAlsoFromHealth(recording) { model.frame.close() } }
                    }
                    .buttonStyle(OutlineButton(color: .stop))
                }
                Button(canTry ? "Delete only here" : "Delete") {
                    asksToDelete = false
                    model.delete(recording)
                    model.frame.close()
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToDelete = false }.buttonStyle(.main)
            }
        }
    }

    private func done() {
        // A route that was opened during the hike is under this page, and else there is only Hikes.
        if model.frame.pages.count > 1 { model.frame.close() } else { model.frame.go(to: model.frame.tab) }
    }

    private var title: some View {
        PageTitle(title: recording.hikeName, text: recording.began) {
            ShareLink(
                item: GPXFile(recording: recording, store: model.store),
                preview: SharePreview("\(recording.hikeName).gpx")
            ) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .buttonStyle(CircleButton(hasGround: false)).accessibilityLabel("Share GPX")
        }
    }

    private var figures: some View {
        ThreeFigures {
            Figure(value: Units.long(recording.distance ?? 0), name: "hiked")
            Figure(value: Units.span(recording.time), name: "walking")
            if let climb = looked?.review?.climb {
                Figure(value: climb.text, name: "up in all")
            } else if looked == nil {
                Figure(value: "–", name: "up in all")
            } else {
                Figure(value: "Not known", name: "up in all", isKnown: false)
            }
        }
    }

    private func paces(_ review: HikeReview, _ pace: Double) -> some View {
        PageBlock(title: Units.isMetric ? "Pace, kilometer by kilometer" : "Pace, mile by mile") {
            Text("\(Units.pace(pace, exactly: true)) \(Units.paceName) on average").font(.subheadline)
                .foregroundStyle(.soft)
                .accessibilityLabel("\(Units.paceSpoken(pace, exactly: true)) on average")
        } content: {
            PaceBars(rows: review.rows)
        }
    }

    private func learned(_ lesson: PaceLesson) -> some View {
        Button { model.frame.open(.pace, at: .tall) } label: {
            HStack(spacing: 10) {
                Text(lesson.text).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline))
                    .foregroundStyle(.ink).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").fontWeight(.bold).foregroundStyle(.lake).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(.mist, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(WordsButton()).accessibilityLabel(Units.spoken(lesson.text))
        .accessibilityHint("Opens your pace").padding(.bottom, 14)
    }
}

/// "Saved", with a tick that closes once.
private struct SavedTitle: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isClosed = false
    @ScaledMetric(relativeTo: .title) private var size = 42.0

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                Circle().fill(.go)
                Tick().trim(from: 0, to: isClosed || reduceMotion ? 1 : 0)
                    .stroke(Color(uiColor: .onGo), style: .init(lineWidth: size / 9, lineCap: .round, lineJoin: .round))
            }
            .frame(width: min(size, 72), height: min(size, 72))
            VStack(alignment: .leading, spacing: 0) {
                Text("Saved").font(.figure).foregroundStyle(.ink)
                Text(name).foregroundStyle(.soft)
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Saved").accessibilityValue(name).accessibilityAddTraits([.isHeader, .isStaticText])
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { isClosed = true } }
    }

    private struct Tick: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.addLines(
                    [(0.28, 0.53), (0.44, 0.69), (0.73, 0.34)].map {
                        CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height)
                    })
            }
        }
    }
}

/// A bar for each mile. The faster it was, the longer.
private struct PaceBars: View {
    let rows: [HikeReview.Row]
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows) { row in
                let layout =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Text(row.title).font(.subheadline).foregroundStyle(.ink)
                        .frame(width: textSize.isAccessibilitySize ? nil : 88, alignment: .leading)
                    // Never so short that its number has no room.
                    PartOfWidth(share: max(row.share, 0.34)) {
                        Text(row.pace).font(.custom("NationalPark-Bold", size: 15, relativeTo: .subheadline))
                            .monospacedDigit()
                            .foregroundStyle(.paper).fixedSize()
                            .padding(.horizontal, 10).frame(minHeight: 32)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .background(.you, in: .rect(cornerRadius: 10))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
                .accessibilityAddTraits(.isStaticText)
            }
        }
    }

    /// A share of the width there is.
    private struct PartOfWidth: Layout {
        let share: Double

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let whole = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 200, height: 32)).width
            let height = subviews.first?.sizeThatFits(ProposedViewSize(width: whole * share, height: nil)).height ?? 0
            return CGSize(width: whole, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(
                at: bounds.origin, proposal: ProposedViewSize(width: bounds.width * share, height: bounds.height))
        }
    }
}

extension HikeRecording {
    /// From start to end without the breaks, s.
    var time: Double { duration(at: startedAt) }

    /// Such as "December 26, 9:41 AM".
    var began: String {
        let date = Date(timeIntervalSince1970: startedAt)
        return "\(Units.day(date)), \(date.formatted(date: .omitted, time: .shortened))"
    }
}

/// The hike as a GPX file, made when it is shared.
private struct GPXFile: Transferable {
    let recording: HikeRecording
    let store: HikeStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { file in
            let xml = HikeGPX.string(name: file.recording.hikeName, fixes: try file.store.track(of: file.recording))
            let name = file.recording.hikeName.replacing("/", with: "-")
            let url = URL.temporaryDirectory.appending(path: "\(name).gpx")
            try xml.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
