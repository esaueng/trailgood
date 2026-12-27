import SwiftUI
import TrailKit

struct HikeListView: View {
    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @State private var search = ""

    private var places: [(name: String, hikes: [Hike])] {
        let found = pack.hikes.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || $0.place.localizedStandardContains(search)
        }
        return Dictionary(grouping: found, by: \.place)
            .map { ($0.key, $0.value.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                ForEach(places, id: \.name) { place in
                    Section(place.name) {
                        ForEach(place.hikes) { hike in
                            NavigationLink(value: hike) { HikeRow(hike: hike) }
                        }
                    }
                }
            }
            .overlay { if places.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, prompt: "Hike or park")
            .navigationTitle("Hikes")
            .navigationDestination(for: Hike.self) { HikeDetailView(hike: $0, pack: pack) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SavedHikesView()
                    } label: {
                        Label("My hikes", systemImage: "clock.arrow.circlepath")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SourcesView(pack: pack)
                    } label: {
                        Label("Sources", systemImage: "info.circle")
                    }
                }
            }
        }
        .alert(
            "Still hiking?",
            isPresented: Binding {
                model.forgotten != nil
            } set: {
                if !$0 { model.forgotten = nil }
            },
            presenting: model.forgotten
        ) { recording in
            Button("End and Save") { model.finish(recording) }
            Button("Keep Going") { Task { await model.goOn(with: recording) } }
        } message: {
            Text(
                "Your hike on \($0.hikeName) from \(Date(timeIntervalSince1970: $0.startedAt), format: .dateTime.month().day().hour().minute()) was never ended."
            )
        }
        .alert(
            "Something went wrong",
            isPresented: Binding {
                model.problem != nil
            } set: {
                if !$0 { model.problem = nil }
            },
            presenting: model.problem
        ) { _ in
            Button("OK") {}
        } message: {
            Text($0)
        }
    }
}

private struct HikeRow: View {
    let hike: Hike

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(hike.name).font(.headline)
            Text(hike.lengthText).font(.subheadline).foregroundStyle(.secondary)
            if hike.isWarned {
                Label(hike.access.title, systemImage: "exclamationmark.octagon.fill")
                    .font(.subheadline).foregroundStyle(.red)
            }
            if hike.confidence == .needsReview {
                Label(hike.confidence.title, systemImage: "questionmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        }
        .labelIconToTitleSpacing(6)
        .labelReservedIconWidth(18)
        .accessibilityElement(children: .combine)
    }
}

struct SourcesView: View {
    let pack: OfflinePack

    var body: some View {
        List {
            Section {
                LabeledContent("Hikes", value: "\(pack.hikes.count)")
                LabeledContent("Updated", value: Units.day(pack.built))
            } footer: {
                Text("Trails change and close. Posted signs and official notices come first.")
            }
            Section("Credits") { Text(pack.attribution).font(.footnote).textSelection(.enabled) }
        }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
    }
}
