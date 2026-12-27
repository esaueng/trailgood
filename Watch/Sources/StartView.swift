import SwiftUI
import TrailKit

/// The hikes, the nearest first. At a trailhead one tap starts that hike.
struct StartView: View {
    let pack: OfflinePack
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let whereabouts = model.whereabouts
        let hikes = pack.hikes.sorted(from: whereabouts.place)
        let here = hikes.first.flatMap { $0.isThere ? $0 : nil }
        NavigationStack {
            List {
                if let here { hereCard(here) }
                Text(whereabouts.place == nil ? "Trails" : here == nil ? "Trails near you" : "Other trails")
                    .font(.now).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                    .listRowBackground(Color.clear)
                if whereabouts.place == nil { locationRow(whereabouts) }
                if model.sender.waiting > 0 {
                    Text(
                        model.sender.waiting == 1
                            ? "1 finished hike goes to your iPhone once that is near."
                            : "\(model.sender.waiting) finished hikes go to your iPhone once that is near."
                    )
                    .font(.words).foregroundStyle(.soft).listRowBackground(Color.clear)
                }
                ForEach(hikes.dropFirst(here == nil ? 0 : 1)) { near in
                    NavigationLink(value: near.hike) { HikeRow(near: near) }
                }
                NavigationLink("About the data") { AboutView(pack: pack) }.font(.words)
            }
            .navigationDestination(for: Hike.self) { HikePage(hike: $0) }
        }
        .task(id: phase) { if phase == .active { await whereabouts.keepLooking() } }
    }

    private func hereCard(_ near: Nearby) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: near.hike) { HikeRow(near: near, isLarge: true) }.buttonStyle(.plain)
            if near.hike.access.status != .closed { StartButton(hike: near.hike) }
        }
        .padding(.vertical, 6)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
    }

    @ViewBuilder private func locationRow(_ whereabouts: Whereabouts) -> some View {
        if let issue = whereabouts.issue {
            Text(issue.text).font(.words).foregroundStyle(.care).listRowBackground(Color.clear)
        } else {
            Button(whereabouts.isLooking ? "Finding you" : "Show the nearest first") {
                Task { await whereabouts.look(asking: true) }
            }
            .font(.heading).foregroundStyle(.lake)
            .disabled(whereabouts.isLooking)
        }
    }
}

private struct HikeRow: View {
    let near: Nearby
    var isLarge = false

    var body: some View {
        let hike = near.hike
        VStack(alignment: .leading, spacing: 2) {
            Text(hike.name).font(isLarge ? .now : .heading).lineHeight(.tight).foregroundStyle(.ink)
                .padding(.bottom, 3)
            Text(hike.summary).foregroundStyle(.ink)
            Text(near.awayText ?? hike.place).foregroundStyle(.soft)
            NoticeFlag(notice: NoticeText(hike))
        }
        .font(.words)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The word and sign for a closure, as in a list.
private struct NoticeFlag: View {
    let notice: NoticeText

    var body: some View {
        if let brief = notice.brief {
            HStack(spacing: 5) {
                NoticeSign(notice: notice)
                Text(brief).fontWeight(.bold).foregroundStyle(notice.color)
            }
        }
    }
}

private struct NoticeSign: View {
    let notice: NoticeText
    @ScaledMetric private var size = 18

    var body: some View {
        if let mark = notice.mark {
            Text(mark).font(.line).foregroundStyle(.careGround)
                .frame(width: size, height: size).background(notice.color, in: .circle)
                .accessibilityHidden(true)
        } else if notice.tone == .stop {
            Sign.closed.image.frame(width: size, height: size).foregroundStyle(notice.color)
        }
    }
}

extension NoticeText {
    fileprivate var color: Color {
        switch tone {
        case .stop: .stop
        case .care: .care
        case .quiet: .ink
        }
    }

    fileprivate var ground: Color {
        switch tone {
        case .stop: .stopGround
        case .care: .careGround
        case .quiet: .mist
        }
    }
}

private struct StartButton: View {
    let hike: Hike
    var isMain = true
    @Environment(WatchModel.self) private var model

    var body: some View {
        let button = Button(model.starting == hike.id ? "Finding you" : "Start hike") { model.start(hike) }
            .disabled(model.starting != nil)
        if isMain {
            button.buttonStyle(.main).handGestureShortcut(.primaryAction)
        } else {
            button.buttonStyle(.outline)
        }
    }
}

/// One hike before it starts, with the same rules as on the phone.
private struct HikePage: View {
    let hike: Hike
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let near = Nearby(hike: hike, away: model.whereabouts.place.map(hike.distance))
        let notice = NoticeText(hike)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hike.name).font(.now).lineHeight(.tight).foregroundStyle(.ink).accessibilityAddTraits(
                        .isHeader)
                    Text(near.awayText ?? hike.place).foregroundStyle(.soft)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        NoticeSign(notice: notice)
                        Text(notice.title).font(.heading).foregroundStyle(notice.color)
                    }
                    Text(notice.text).foregroundStyle(.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(notice.ground, in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("notice")
                Text(hike.summary).foregroundStyle(.ink)
                buttons(near)
                DrawnMap(ground: MapGround(hike))
                    .frame(height: 130).clipShape(.rect(cornerRadius: 22))
                    .accessibilityElement().accessibilityLabel("Map of \(hike.name)")
            }
            .font(.words)
            .padding(.horizontal, 4)
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { if model.session == nil, model.ask == nil { model.cancelStart() } }
    }

    @ViewBuilder private func buttons(_ near: Nearby) -> some View {
        if hike.access.status == .closed {
            Button("Find another trail") { dismiss() }.buttonStyle(.main)
        } else if near.isThere {
            StartButton(hike: hike)
        } else {
            if hike.givesDirections {
                Button(hike.toWhere) { hike.drive(from: model.whereabouts.place) }.buttonStyle(.main)
            } else {
                Button("Find another trail") { dismiss() }.buttonStyle(.main)
            }
            StartButton(hike: hike, isMain: false)
        }
    }
}

/// What has to be asked before a hike starts.
struct AskView: View {
    let ask: WatchModel.Ask
    @Environment(WatchModel.self) private var model

    var body: some View {
        let hike = ask.hike
        switch ask {
        case .tooFar:
            QuestionView(question: .tooFar(model.whereabouts.place.map(hike.distance))) {
                if hike.givesDirections {
                    Button(hike.toWhere) {
                        model.ask = nil
                        hike.drive(from: model.whereabouts.place)
                    }
                    .buttonStyle(.main)
                    notNow
                } else {
                    Button("Not now") { model.ask = nil }.buttonStyle(.main)
                }
            }
        case .warned:
            QuestionView(question: .warned(NoticeText(hike))) {
                Button("Start hike") {
                    model.ask = nil
                    model.start(hike, isWarned: true)
                }
                .buttonStyle(.main)
                notNow
            }
        case .permission:
            QuestionView(
                question: StartQuestion(
                    title: "We tap your wrist when you leave the trail",
                    texts: [
                        "And when you come near a closed part. For that, TrailGood needs your location, and a workout in Apple Health to go on with the screen off. Notifications take over if that workout stops.",
                        "Your hike is saved on this watch and your iPhone, and in their backups. TrailGood never sends it anywhere else.",
                    ])
            ) {
                Button("Allow and start") {
                    model.ask = nil
                    model.allowAndStart(hike)
                }
                .buttonStyle(.main)
                notNow
            }
        }
    }

    private var notNow: some View { Button("Not now") { model.ask = nil }.buttonStyle(.outline) }
}

private struct AboutView: View {
    let pack: OfflinePack

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("About the data").font(.now).accessibilityAddTraits(.isHeader)
                Text("\(pack.hikes.count) trails in Northeast Michigan, put together on \(Units.day(pack.built)).")
                Text("Trails change and close. Posted signs and official notices come first.")
                Text(pack.attribution).font(.footnote)
            }
            .font(.words).foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }
}
