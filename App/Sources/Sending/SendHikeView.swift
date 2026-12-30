import SwiftUI
import TrailKit

/// Sends a finished hike to TrailGood, to help the map: on the map exactly what goes and what stays here, and on the sheet
/// how much is left out, who sees it and for how long. The same page takes it back. The privacy policy in
/// `site/public/privacy.html` says the same, so change both.
struct SendHikeView: View {
    let recording: HikeRecording
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var cut: Cut?
    @State private var walked: [[Coordinate]]?

    private struct Cut {
        var reach: HikeCut.Reach
        /// Nil when the recording can't be read.
        var cut: HikeCut?
    }

    private var sending: Sending { model.sending }
    private var state: SentHikes.State? { sending.states[recording.id] }
    /// It can be sent, for the first time or again.
    private var isOpen: Bool { state == nil || state == .takenBack || state == .refused }
    /// What is on the map now, if that is what the hiker has chosen. Nothing else is ever sent.
    private var shown: HikeCut? { cut?.reach == Sending.reach.value ? cut?.cut : nil }

    var body: some View {
        let walked = walked ?? model.knownLines(of: recording) ?? []
        // With the largest text it has no room next to the map, and nobody may send without having come by it.
        let isInPage = textSize.isAccessibilitySize && isOpen
        SheetPage(hasButtons: !isInPage) {
            PageTitle(title: "Help the map", text: recording.hikeName)
            if isOpen { figures.padding(.top, 12) }
            news.padding(.top, 10).padding(.bottom, 16)
        } content: {
            if isOpen { choice }
            facts
            if isInPage { VStack(alignment: .leading, spacing: 12) { send }.padding(.top, 24) }
        } buttons: {
            if isOpen { send } else { buttons }
        }
        .onMap(
            MapScene(trails: nil, parting: parting(of: walked), label: "Map of what goes and what stays here"),
            MapArea(around: walked.joined()).map(MapCamera.around) ?? .free
        )
        .task { self.walked = await model.lines(of: recording) }
        .task(id: Sending.reach.value) {
            let reach = Sending.reach.value
            let new = await sending.cut(of: recording, leavingOut: reach)
            if !Task.isCancelled { cut = Cut(reach: reach, cut: new) }
        }
    }

    private func parting(of walked: [[Coordinate]]) -> MapScene.Parting {
        // What was sent lies over the whole walk, so only the rest of that shows.
        if !isOpen { return .init(goes: sending.line(of: recording)?.pieces ?? [], staysHere: walked) }
        // Until it is known, nothing looks as if it went.
        guard let cut = shown else { return .init(staysHere: walked) }
        return .init(goes: cut.line.pieces, staysHere: cut.staysHere, circles: cut.circles)
    }

    // MARK: At the top

    private var figures: some View {
        ThreeFigures {
            Figure(value: shown.map { Units.long($0.line.length) } ?? "–", name: "goes, the blue line")
            Figure(value: shown.map { Units.long($0.lengthHere) } ?? "–", name: "stays here, the gray dots")
        }
    }

    /// How it stands, in a sentence or two.
    @ViewBuilder private var news: some View {
        switch state {
        case .waiting, .leaving:
            Standing(
                title: sending.isBusy
                    ? "Sending" : sending.problem == .noConnection ? "Waiting for a connection" : "Not sent yet",
                text: sending.isBusy || sending.problem == .noConnection
                    ? "While it’s open, TrailGood tries again about once a minute, but never while it follows a hike on this iPhone."
                    : "Our server can’t take it right now. While it’s open, TrailGood tries again about once a minute.")
        case .sent:
            Standing(title: "Sent. Thank you", text: "The blue line is what we got. You can take it back at any time.")
        case .takingBack:
            Standing(
                title: "Taking it back",
                text:
                    "It may still be on our server until this has worked. While it’s open, TrailGood tries again about once a minute."
            )
        case .takenBack:
            VStack(alignment: .leading, spacing: 10) {
                Standing(title: "Taken back", text: "Nothing of this hike is on our server.")
                problem
            }
        case .refused:
            VStack(alignment: .leading, spacing: 0) {
                CareNotice(
                    "Our server didn’t take this hike. Get the newest TrailGood from the App Store, and then send it again."
                )
                problem
            }
        case nil: problem
        }
    }

    /// Why it can't be sent.
    @ViewBuilder private var problem: some View {
        let least = Units.isMetric ? "400 m" : "¼ mile"
        if let cut, cut.cut == nil {
            CareNotice("This hike can’t be read right now. Try again later.")
        } else if let problem = shown?.problem {
            switch problem {
            case .tooShort:
                CareNotice(
                    "Too little of this hike is left to send. It takes at least \(least) after both ends are left out.")
            case .notInMichigan:
                CareNotice("This hike can’t be sent, as TrailGood only has trails in Michigan.")
            }
        }
    }

    private struct Standing: View {
        let title: String
        let text: String

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("sending-state")
                Text(text).foregroundStyle(.soft)
            }
        }
    }

    // MARK: On the page

    @ViewBuilder private var choice: some View {
        GroupName("Leave out at both ends").padding(.top, -14)
        Segments(
            name: "Leave out at both ends",
            choices: Units.isMetric
                ? [(.quarterMile, "400 m"), (.halfMile, "800 m"), (.mile, "1.6 km")]
                : [(.quarterMile, "¼ mile"), (.halfMile, "½ mile"), (.mile, "1 mile")],
            chosen: Sending.reach.binding(\.self))
        SmallPrint(
            "At least this much stays here around where you began and ended, around long stops, and around drives that TrailGood notices. A slow drive can look like a walk, so look at the blue line before you send it. The circles are larger and a little off on purpose, so that they don’t point at your door."
        )
    }

    @ViewBuilder private var facts: some View {
        GroupName("What goes")
        SettingsList {
            FactLine(
                "Only the blue line", nil,
                "No name, no date or time, no speed, and nothing about you or your iPhone.")
            FactLine(
                "Who sees it", nil,
                "A person at TrailGood compares it with our map. Your line is never published, only a trail that we draw with its help."
            )
            FactLine(
                "For how long", nil,
                "Until we have looked at it, and never much longer than a year. You can take it back here before that, but a trail we have drawn stays. If you delete TrailGood, you can’t take it back anymore."
            )
            FactLine(
                "What our server sees", nil,
                "The IP address of your connection, which we don’t keep. Cloudflare runs the server for us, and keeps a list of some requests for about a month."
            )
        }
    }

    // MARK: Buttons

    @ViewBuilder private var send: some View {
        Text(
            "By sending it you agree that a trail we draw with its help is published for everyone, under the Open Database License."
        )
        .font(.subheadline).foregroundStyle(.soft).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        Button("Send") {
            guard let shown else { return }
            attempt { try sending.send(shown, of: recording) }
        }
        .buttonStyle(.main).disabled(shown == nil || shown?.problem != nil)
    }

    @ViewBuilder private var buttons: some View {
        switch state {
        case .waiting, .leaving:
            Button(sending.isBusy ? "Sending" : "Try now") { sending.run() }
                .buttonStyle(MainButton(isBusy: sending.isBusy)).disabled(sending.isBusy)
            Button("Don’t send it") { attempt { try sending.takeBack(recording) } }.buttonStyle(.quiet)
        case .takingBack:
            Button(sending.isBusy ? "Taking it back" : "Try now") { sending.run() }
                .buttonStyle(MainButton(isBusy: sending.isBusy)).disabled(sending.isBusy)
        default:
            Button("Take it back") { attempt { try sending.takeBack(recording) } }.buttonStyle(.outline)
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { model.problem = "That didn’t work. \(error.localizedDescription)" }
    }
}

/// On the page of a finished hike: one quiet line, and nothing else ever asks.
struct SendLine: View {
    let recording: HikeRecording
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.sending.isOffered(for: recording) {
            SettingsList {
                PageLine("Help the map with this hike", standing, page: .send(recording), at: .half)
            }
            .padding(.bottom, 14)
        }
    }

    private var standing: String? {
        switch model.sending.states[recording.id] {
        case .waiting, .leaving: "Waiting"
        case .sent: "Sent"
        case .takingBack: "Taking it back"
        case .takenBack: "Taken back"
        case .refused: "Not taken"
        case nil: nil
        }
    }
}

extension Sending {
    /// What happens to the copies when these hikes are deleted. Nil when there are none.
    func textBeforeDeleting(_ hikes: [HikeRecording]) -> String? {
        let states = hikes.compactMap { self.states[$0.id] }
        let there = states.count { [.leaving, .sent, .takingBack].contains($0) }
        if hikes.count == 1 {
            if there == 1 {
                return
                    "What you sent of it to TrailGood is deleted there too. That needs a connection, and TrailGood open."
            }
            return states.first == .waiting ? "It’s still waiting to be sent to TrailGood, and won’t be then." : nil
        }
        if there > 0 {
            return
                "You sent \(there) of them to TrailGood. What we got is deleted there too. That needs a connection, and TrailGood open for a few minutes."
        }
        return states.contains(.waiting) ? "What still waits to be sent to TrailGood won’t be." : nil
    }
}
