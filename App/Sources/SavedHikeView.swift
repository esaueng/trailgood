import SwiftUI
import TrailKit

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
    /// The photo that is open large.
    @State private var photo: OpenPhoto?
    @Environment(\.isOpen) private var isOpen

    /// Nil inside when the recording can't be read.
    private struct Looked { var review: HikeReview? }
    /// The page reads all of it again for another recording of the hike. Its parts are miles or kilometers.
    private struct Occasion: Hashable {
        let version: HikeStore.Version?
        var isMetric = false
    }
    private struct OpenPhoto: Identifiable { let id: HikePhoto.ID }

    var body: some View {
        let version = model.versions[recording.id]
        let walked = walked ?? model.knownLines(of: recording) ?? []
        let photos = model.photos.of(recording.id) ?? []
        SheetPage {
            if isNew { SavedTitle(name: recording.hikeName) } else { title }
            figures.padding(.top, 12).padding(.bottom, 14)
        } content: {
            // Of a few steps there is nothing to walk again.
            if recording.distance ?? 0 >= 100 {
                RouteOfHike(recording: recording).padding(.bottom, 14)
            }
            PhotosBlock(recording: recording) { photo = OpenPhoto(id: $0) }
            if let review = looked?.review, let pace = review.pace, !review.parts.isEmpty { paces(review, pace) }
            HeartBlock(recording: recording)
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
                // Until all of the trail is there it is one of the others on the map.
                trails: .init(without: Set([full?.id].compactMap(\.self))),
                walk: MapScene.Walk(hike: full, walked: walked, isOver: true),
                photos: photos.isEmpty ? nil : scene(of: photos),
                label: "Map of where you walked\(PhotoWords.onMap(photos))"),
            MapArea(around: walked.joined()).map(MapCamera.around) ?? .free
        )
        .onChange(of: model.frame.map.tappedPhoto) {
            guard isOpen, let tapped = model.frame.map.tappedPhoto else { return }
            (photo, model.frame.map.tappedPhoto) = (OpenPhoto(id: tapped), nil)
        }
        .fullScreenCover(item: $photo) { PhotoViewer(hike: recording.id, shown: $0.id) }
        .task { await model.photos.read(recording.id) }
        .task(id: Occasion(version: version)) {
            let lines = await model.lines(of: recording)
            if !Task.isCancelled { self.walked = lines }
        }
        .task { full = try? await edition?.hike(recording.hikeID) }
        .task(id: Occasion(version: version, isMetric: Units.isMetric)) {
            let review = await model.review(of: recording)
            if !Task.isCancelled { looked = Looked(review: review) }
        }
        .task(id: Occasion(version: version)) { lesson = await model.paces.lesson(of: recording.id) }
        .sheet(isPresented: $asksToDelete) {
            let isOfWatch = recording.isWorkoutOfWatch == true
            // What the watch saved may be out of reach here, and is for sure while TrailGood may not add anything.
            let canTry = recording.healthWorkout != nil && (!isOfWatch || model.health.access == .allowed)
            AskSheet(
                title: "Delete this hike?",
                texts: ["\(recording.hikeName), \(Units.long(recording.distance ?? 0)). You can’t undo this."]
                    + (model.plan(madeOf: recording).map {
                        ["The route you made of it, “\($0.route.name)”, stays in Plan, with the line you walked."]
                    } ?? [])
                    + (recording.healthWorkout == nil
                        ? []
                        : [
                            !isOfWatch
                                ? "It was also saved to Apple Health. Remove it there too?"
                                : canTry
                                    ? "Your Apple Watch also saved it to Apple Health. Remove it there too? If that doesn’t work from your iPhone, TrailGood tells you."
                                    : "Your Apple Watch also saved it to Apple Health, where it stays. You can delete it in the Health app."
                        ])
                    + [
                        PhotoWords.beforeDeleting(photos.count),
                        model.sentPhotos.textBeforeDeleting(model.sentPhotos.entries(of: recording.id)),
                        model.sending.textBeforeDeleting([recording]),
                    ]
                    .compactMap(\.self)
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

    private func scene(of photos: [HikePhoto]) -> MapScene.Photos {
        MapScene.Photos(
            hike: recording.id, photos: photos,
            files: Dictionary(
                photos.map { ($0.id, model.photos.picture(of: $0.id, in: recording.id)) }, uniquingKeysWith: { $1 }))
    }

    private func done() {
        // A route that was opened during the hike is under this page, and else there is only Hikes.
        if model.frame.pages.count > 1 { model.frame.close() } else { model.frame.go(to: model.frame.tab) }
    }

    private var title: some View {
        PageTitle(title: recording.hikeName, text: recording.began) {
            ShareHike(recording: recording, store: model.store)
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
        Button {
            model.frame.open(.pace, at: .tall)
        } label: {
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

/// Makes a route of a finished hike, to walk it again, and opens the one that was made of it.
private struct RouteOfHike: View {
    let recording: HikeRecording
    @Environment(AppModel.self) private var model
    @State private var made: AppModel.Walked?
    @State private var name = ""
    /// Works it out, which takes a moment.
    @State private var making: Task<Void, Never>?
    @State private var isSaving = false

    var body: some View {
        let saved = model.plan(madeOf: recording)
        Button {
            if let saved { model.show(saved.id) } else { make() }
        } label: {
            HStack(spacing: 14) {
                Group {
                    if making == nil {
                        Image(
                            systemName: saved == nil ? "point.topleft.down.to.point.bottomright.curvepath" : "checkmark"
                        )
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(.lake)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(saved == nil ? "Save as a route" : "Open your route")
                        .font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).foregroundStyle(.ink)
                    Text(saved?.route.name ?? "To hike it again later. \(promise)")
                        .font(.subheadline).foregroundStyle(.soft)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").fontWeight(.bold).foregroundStyle(.lake).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 56)
            .background(.mist, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(WordsButton())
        // Until the routes are read nobody knows whether there is one.
        .disabled(making != nil || !model.hasReadRoutes)
        .task { await model.hurryRoutes() }
        .onDisappear { making?.cancel() }
        .sheet(item: $made) { made in
            NameSheet(title: "Name your route", texts: texts(of: made), name: $name) { save(made.plan.route) }
        }
    }

    private var promise: String {
        "It stays on your own devices\(model.hikers.isOffered ? ", unless you publish it" : "")."
    }

    private func make() {
        guard making == nil else { return }
        making = Task {
            let route = await model.route(of: recording)
            making = nil
            if Task.isCancelled { return }
            guard let route else {
                model.problem = "There’s too little of this hike to make a route of it."
                return
            }
            (name, made) = (route.plan.route.name, route)
        }
    }

    private func texts(of made: AppModel.Walked) -> [String] {
        let plan = made.plan
        var texts: [String] = []
        if made.left > 0 {
            let all = plan.route.length + made.left
            texts.append(
                "GPS was missing for a while, so the route is only the longest part of your hike: \(Units.long(plan.route.length)) of \(Units.long(all))."
            )
        }
        if !plan.isReady {
            texts.append("A part of it is closed now, so you can’t follow it until that is open again.")
        }
        return texts
    }

    private func save(_ route: Route) {
        guard !isSaving else { return }
        isSaving = true
        var route = route
        route.name = Route.clean(name)
        Task {
            _ = await model.save(route)
            (isSaving, made) = (false, nil)
        }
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
