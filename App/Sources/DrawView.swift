import SwiftUI
import TrailKit

/// A route is drawn on the map: every tap goes on along the trails. With the sheet up the same is a list, without the map.
struct DrawView: View {
    let drawing: RouteDrawing
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    @Environment(\.dynamicTypeSize) private var textSize

    private var frame: Frame { model.frame }
    private var isList: Bool { frame.sheet.stop != .low }

    var body: some View {
        @Bindable var drawing = drawing
        SheetPage(hasButtons: !drawing.isEmpty) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 12) {
                    if let refusal = drawing.refusal { RefusalView(text: refusal) }
                    if let soFar = drawing.soFar {
                        RouteNumbers(length: soFar.length, shape: soFar.shape, climb: soFar.climb, isBrief: true)
                    } else if drawing.refusal == nil {
                        hint
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    drawing.leave { frame.close() }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(CircleButton()).accessibilityLabel("Close")
            }
            .padding(.top, 2).padding(.bottom, 8)
            // The map has to keep some room next to the words. In the list they are as large as anywhere.
            .dynamicTypeSize(...(isList ? .accessibility5 : .accessibility2))
        } content: {
            DrawList(drawing: drawing, edition: edition).padding(.top, 6)
                // With the sheet down only its first line would look out from under the buttons.
                .opacity(isList || frame.sheet.isDragged ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isList || frame.sheet.isDragged)
                .accessibilityHidden(!isList)
        } buttons: {
            buttons.dynamicTypeSize(...(isList ? .accessibility5 : .accessibility2))
        }
        .onMap(
            MapScene(
                trails: .init(areDotsOnlyFar: true), drawing: drawing.scene,
                label: "Map to draw a route on. The list does the same without the map."),
            camera
        )
        .task(id: isOpen) { if isOpen { await model.whereabouts.keepLooking() } }
        .onChange(of: frame.map.sight, initial: true) {
            if isOpen, let view = frame.map.sight?.view { drawing.look(at: view.middle, metres: view.metres) }
        }
        .onChange(of: isList) { drawing.forgetRefusal() }
        .onChange(of: drawing.changes) { tell() }
        .onChange(of: drawing.refusal) { if drawing.refusal != nil { tell() } }
        .sheet(isPresented: $drawing.asksToLeave) {
            AskSheet(title: "Leave without saving?", texts: ["The route you drew is gone then."]) {
                Button("Keep drawing") { drawing.asksToLeave = false }.buttonStyle(.main)
                Button("Leave") { drawing.leaveNow() }.buttonStyle(OutlineButton(color: .stop))
            }
        }
    }

    /// All of the route to change, until the first tap.
    private var camera: MapCamera {
        guard drawing.isAsItWas, let line = drawing.plan?.route.line else { return .here }
        return MapArea(around: line).map(MapCamera.around) ?? .here
    }

    // MARK: What to do now

    private var hint: some View {
        let (title, text) = words
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.custom("NationalPark-ExtraBold", size: 24, relativeTo: .title2)).foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            if let text { Text(text).font(.callout).foregroundStyle(.soft) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hint")
    }

    private var words: (title: String, text: String?) {
        if drawing.isUnreadable {
            return ("No trails", "TrailGood can’t read the trails here. Look for new trails in Settings.")
        }
        if drawing.isReading, drawing.scene.waiting != nil || drawing.listed != nil {
            return ("One moment", "Reading the trails here.")
        }
        guard drawing.isEmpty else {
            return isList ? ("Where to?", nil) : ("Now tap where to go", "It takes the shortest way there.")
        }
        if isList {
            return drawing.listed.map { ("Where do you start?", $0.name) } ?? ("Where do you want to hike?", nil)
        }
        return (
            "Tap a trail to start", frame.map.isFar ? "From here a tap looks closer." : "Your route follows the trails."
        )
    }

    /// What has just changed, for someone who can't see it.
    private func tell() {
        let words: String
        if let refusal = drawing.refusal {
            words = "\(refusal.title). \(refusal.text)"
        } else if let soFar = drawing.soFar {
            words = "\(Units.spoken(Units.long(soFar.length))) so far"
        } else {
            words = drawing.isEmpty ? "No route yet" : "The route starts here"
        }
        AccessibilityNotification.Announcement(words).post()
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        if textSize.isAccessibilitySize {
            // There is no room for one that can't be used yet.
            if drawing.soFar != nil { save }
            HStack(spacing: 10) {
                undo
                back
            }
        } else {
            HStack(spacing: 10) {
                undo
                back.fixedSize(horizontal: true, vertical: false)
                save
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.custom("NationalPark-Bold", size: 18, relativeTo: .title3))
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private var undo: some View {
        Button {
            drawing.undo()
        } label: {
            Image(systemName: "arrow.uturn.backward").font(.system(size: 20, weight: .bold))
        }
        .buttonStyle(.outline).frame(width: 58)
        .accessibilityLabel("Undo")
    }

    /// Asks only when there are two ways.
    @ViewBuilder private var back: some View {
        let (loop, same) = (drawing.builder?.lengthOfLoop, drawing.builder?.lengthThereAndBack)
        if let loop, let same {
            Menu {
                Button("Loop, \(Units.long(loop))") { drawing.closeLoop() }
                Button("There and back, \(Units.long(same))") { drawing.goBack() }
            } label: {
                label("Back to start")
            }
            .menuStyle(.button).buttonStyle(.outline)
        } else {
            Button {
                drawing.goBack()
            } label: {
                label("Back to start")
            }.buttonStyle(.outline)
                .disabled(same == nil).opacity(same == nil ? 0.5 : 1)
        }
    }

    private var save: some View {
        Button {
            drawing.save()
        } label: {
            label("Save route")
        }.buttonStyle(.main).disabled(!drawing.canSave)
    }
}

// MARK: The list

/// The same as on the map, one junction after the other, for those who can't see or tap it.
private struct DrawList: View {
    let drawing: RouteDrawing
    let edition: Edition

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let builder = drawing.builder, !builder.isEmpty {
                places(to: builder)
            } else if let hike = drawing.listed {
                if let builder = drawing.builder {
                    starts(on: hike, of: builder)
                } else if drawing.isReading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 16)
                }
                if drawing.plan == nil, !drawing.isReading {
                    Button("Another trail") { drawing.chooseAnother() }.buttonStyle(.quiet)
                }
            } else {
                ChooseHike(drawing: drawing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("route-list")
    }

    private func places(to builder: RouteBuilder) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Until there is a route the first line says it.
            if builder.isRoute {
                Text("Where to?").font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            }
            let choices = builder.choices
            ForEach(choices.filter { !$0.isBack } + choices.filter(\.isBack)) { choice in
                ChoiceRow(text: ChoiceText(choice, of: builder.hikes.count)) { drawing.take(choice) }
                    .disabled(choice.refusal != nil)
            }
            if builder.isRoute {
                Button("Start over") { drawing.startOver() }.buttonStyle(ChipButton()).padding(.top, 14)
            }
        }
    }

    private func starts(on hike: Hike, of builder: RouteBuilder) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // With its parking, which an outline hasn't.
            let hike = builder.network.hikes.first { $0.id == hike.id } ?? hike
            let starts = builder.starts(on: hike)
            if starts.isEmpty { Text("We know no place to start here.").foregroundStyle(.ink) }
            ForEach(Array(starts.enumerated()), id: \.element) { index, start in
                ChoiceRow(text: ChoiceText(start, of: hike, number: index + 1)) { drawing.begin(at: start) }
            }
        }
    }
}

/// First of all, where in Michigan.
private struct ChooseHike: View {
    let drawing: RouteDrawing
    @Environment(AppModel.self) private var model
    @FocusState private var isTyping: Bool
    @State private var search = ""
    @State private var found: [Nearby]?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            TextField("Trail or park", text: $search)
                .font(.button).foregroundStyle(.ink).submitLabel(.search).autocorrectionDisabled().focused($isTyping)
                .padding(.horizontal, 14).frame(minHeight: 56)
                .background(.mist, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.soft, lineWidth: 1.5) }
                .padding(.bottom, 6)
            let hikes = (found ?? model.nearby.hikes).filter { !$0.hike.isShut }
            if hikes.isEmpty { Text("No trail has that name.").foregroundStyle(.ink).padding(.vertical, 12) }
            ForEach(hikes) { near in
                ChoiceRow(text: ChoiceText(title: near.hike.name, text: near.hike.place)) {
                    isTyping = false
                    drawing.choose(near.hike)
                }
            }
        }
        .task(id: search) {
            guard !search.isEmpty, let words = model.search else { return found = nil }
            let hikes = await Self.find(search, in: model.nearby.hikes, with: words)
            if !Task.isCancelled { found = hikes }
        }
        .onChange(of: isTyping) {
            model.frame.sheet.isTyping = isTyping
            // The keyboard is over the lower half.
            if isTyping { model.frame.sheet.settle(at: .tall) }
        }
        .onChange(of: model.frame.sheet.stop) { if model.frame.sheet.stop == .low { isTyping = false } }
        .onDisappear { model.frame.sheet.isTyping = false }
    }

    @concurrent
    private static func find(_ text: String, in hikes: [Nearby], with words: HikeSearch) async -> [Nearby] {
        words.find(text, in: hikes)
    }
}

private struct ChoiceRow: View {
    let text: ChoiceText
    let act: () -> Void

    var body: some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        if text.isClosed { Sign.closed.image.frame(width: 22, height: 22).foregroundStyle(.stop) }
                        Text(text.title).font(.heading).foregroundStyle(text.isClosed ? .stop : .lake)
                    }
                    Text(text.text).foregroundStyle(.ink)
                }
                .padding(.vertical, 12).frame(minHeight: 60)
                Rectangle().fill(.rule).frame(height: 1)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// Why a tap can't be followed.
struct RefusalView: View {
    let text: RefusalText

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                if text.isClosed { Sign.closed.image.frame(width: 22, height: 22).foregroundStyle(.stop) }
                Text(text.title).font(.heading).foregroundStyle(text.isClosed ? .stop : .care)
            }
            Text(text.text).font(.callout).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(text.isClosed ? .stopGround : .careGround, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("refusal")
    }
}

/// How long a route takes, how far it is and how much it goes up. The numbers roll when the route changes.
struct RouteNumbers: View {
    let length: Double
    let shape: Route.Shape
    let climb: Climb?
    /// Nobody can say how long it takes where there is no trail we know.
    var hasTime = true
    /// Smaller, next to the close button.
    var isBrief = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group { if isBrief, textSize.isAccessibilitySize { inTwoLines } else { figures } }
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: length)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("route-figures")
    }

    /// Three numbers one under the other would leave no map.
    private var inTwoLines: some View {
        let time = model.paces.pace.forecast(for: length, climb: climb)
        let long = time.map { "About \(Units.duration(hours: $0.time / 3600)), " } ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(long)\(Units.long(length))").font(.smallFigure).foregroundStyle(.ink)
            Text("\(shape.text), \(climb?.text ?? "climb not known")").font(.callout)
                .foregroundStyle(.soft)
        }
        .accessibilityElement(children: .combine)
    }

    private var figures: some View {
        let pace = model.paces.pace
        return ThreeFigures {
            if !hasTime {
                Figure(value: "Not known", name: "how long", isKnown: false)
            } else if let time = pace.forecast(for: length, climb: climb) {
                Figure(value: Units.duration(hours: time.time / 3600), name: pace.about(isLevel: climb == nil))
            } else {
                Figure(value: "Over a day", name: "of walking", isKnown: false)
            }
            Figure(value: Units.long(length), name: shape.text)
            if let climb {
                let isFlat = climb.up < Climb.hardlyAny
                Figure(value: isFlat ? "Flat" : Units.height(climb.up), name: isFlat ? "hardly any climb" : "up in all")
            } else {
                Figure(value: "Not known", name: "up in all", isKnown: false)
            }
        }
        .environment(\.isFigureSmall, isBrief)
    }
}

/// Asks what to call a route.
struct NameSheet: View {
    let title: String
    /// What to know before saving.
    var texts: [String] = []
    @Binding var name: String
    let save: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        AskSheet(title: title, texts: texts) {
            HStack(spacing: 0) {
                TextField("Name", text: $name)
                    .font(.button).foregroundStyle(.ink).focused($isTyping).submitLabel(.done)
                    .padding(.leading, 14).frame(minHeight: 56)
                    .accessibilityIdentifier("route-name")
                if !name.isEmpty {
                    Button {
                        name = ""
                        isTyping = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.soft)
                            .frame(minWidth: 48, minHeight: 56)
                            .padding(.trailing, 4).contentShape(.rect)
                    }
                    .accessibilityLabel("Clear the name")
                }
            }
            .background(.mist, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.soft, lineWidth: 1.5) }
            Button("Save", action: save).buttonStyle(.main).disabled(Route.clean(name).isEmpty)
        }
    }
}
