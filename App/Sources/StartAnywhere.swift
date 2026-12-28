import SwiftUI
import TrailKit

/// Starts a hike without a trail or route, right where the hiker is, with what has to be asked first.
struct StartAnywhere: View {
    private enum Ask: String, Identifiable {
        case noMap, permission
        var id: Self { self }
    }

    /// Only its words, for where no trail was found.
    var isLink = false
    @Environment(AppModel.self) private var model
    @State private var ask: Ask?
    @State private var starting: Task<Void, Never>?

    var body: some View {
        button
            .disabled(starting != nil)
            .accessibilityIdentifier("start-anywhere")
            // Nothing starts once the hiker has gone somewhere else.
            .onDisappear { starting?.cancel() }
            .sheet(item: $ask) { ask in
                switch ask {
                case .noMap:
                    NoMapSheet(missing: missing) {
                        self.ask = nil
                    } start: {
                        after(askForPermission)
                    }
                case .permission:
                    PermissionSheet(
                        title: "TrailGood needs your location",
                        text:
                            "It saves where you walk, leads you back the way you came, and warns you near the closed parts it knows of. For that it also has to be allowed to notify you."
                    ) {
                        self.ask = nil
                        run {
                            if !Whereabouts.isAllowed { await model.whereabouts.lookBriefly(asking: true) }
                            await begin()
                        }
                    } notNow: {
                        self.ask = nil
                    }
                }
            }
    }

    @ViewBuilder private var button: some View {
        if isLink {
            Button(starting == nil ? "Start a hike without a trail" : "Finding you", action: start).buttonStyle(.quiet)
        } else {
            Button(action: start) { card }.buttonStyle(WordsButton()).accessibilityElement(children: .combine)
        }
    }

    private var card: some View {
        HStack(spacing: 14) {
            Image("hikes").resizable().frame(width: 46, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(starting == nil ? "Start a hike" : "Finding you")
                    .font(.custom("NationalPark-ExtraBold", size: 22, relativeTo: .title2))
                Text("No trail needed. It saves where you walk and leads you back.").font(.callout)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(starting == nil ? Color.onLake : .ink)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(starting == nil ? Color.lake : .mist, in: .rect(cornerRadius: 24))
        .contentShape(.rect(cornerRadius: 24))
    }

    private var missing: [RegionMap] {
        model.whereabouts.place.map { model.maps.missing(model.regions(near: $0)) } ?? []
    }

    /// One thing after the other, and nothing more once the hiker has gone somewhere else.
    private func run(_ steps: @escaping () async -> Void) {
        guard starting == nil else { return }
        starting = Task {
            await steps()
            starting = nil
        }
    }

    private func start() {
        run {
            await model.whereabouts.lookBriefly()
            if Task.isCancelled { return }
            if missing.isEmpty { await askForPermission() } else { ask = .noMap }
        }
    }

    /// The next question comes in the same place, once this one is gone.
    private func after(_ steps: @escaping () async -> Void) {
        ask = nil
        run {
            try? await Task.sleep(for: .milliseconds(400))
            await steps()
        }
    }

    private func askForPermission() async {
        let hasToAsk = await PermissionSheet.hasToAsk()
        if Task.isCancelled { return }
        if hasToAsk { ask = .permission } else { await begin() }
    }

    private func begin() async {
        if Task.isCancelled { return }
        await model.start(.withoutTrail(named: HikeSession.noName))
    }
}
