import SwiftUI
import TrailKit

struct HikeDetailView: View {
    let hike: Hike
    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @State private var asksToStart = false
    @State private var isStarting = false

    var body: some View {
        List {
            Section {
                HikeMapView(hike: hike, pack: pack)
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("© OpenStreetMap contributors")
            }
            if hike.isWarned { Section { accessRow } }
            Section {
                LabeledContent("Length", value: hike.lengthText)
                if let around = hike.circuitMiles {
                    LabeledContent("Around the outside", value: Units.long(miles: around))
                }
                if let climb = hike.climbFeet { LabeledContent("Climb", value: "about \(Units.height(feet: climb))") }
                if let surface = hike.surface { LabeledContent("Surface", value: surface) }
                ForEach(hike.access.season, id: \.self) { LabeledContent("Managed season", value: $0) }
                LabeledContent(
                    "Parking on the map", value: hike.parking.isEmpty ? "None known" : "\(hike.parking.count)")
            } footer: {
                if let apart = hike.endsApart {
                    Text("The two ends are about \(Units.short(apart)) apart, which the length leaves out.")
                }
                if hike.shape == .network || hike.shape == .disconnected {
                    Text("This is a trail system with no set route. The length counts every trail in it.")
                }
            }
            Section {
                row(
                    hike.confidence.title, hike.confidence.explanation, icon: "checkmark.seal",
                    color: hike.confidence.color)
                ForEach(hike.issues, id: \.self) { Text($0).font(.subheadline) }
                if !hike.isWarned { accessRow }
            } header: {
                Text("How sure is this?")
            } footer: {
                Text("From \(hike.sources.formatted()). Posted signs come first.")
            }
        }
        .navigationTitle(hike.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                if hike.isWarned { asksToStart = true } else { start() }
            } label: {
                Text("Start Hike").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(isStarting)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .alert(hike.access.title, isPresented: $asksToStart) {
            Button("Start Anyway", role: .destructive) { start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(hike.access.explanation) Follow posted signs.")
        }
    }

    private var accessRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(
                hike.access.title, hike.access.explanation,
                icon: hike.isWarned ? "exclamationmark.octagon.fill" : "signpost.right",
                color: hike.isWarned ? .red : .secondary)
            ForEach(hike.access.notes, id: \.self) { Text($0).font(.subheadline) }
        }
    }

    private func row(_ title: String, _ text: String, icon: String, color: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                // Never cut short: these lines say what the map cannot.
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
    }

    private func start() {
        isStarting = true
        Task {
            await model.start(hike)
            isStarting = false
        }
    }
}
