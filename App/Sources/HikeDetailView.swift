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
            Text("\(hike.accessExplanation) Follow posted signs.")
        }
    }

    private var accessRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(
                hike.access.title, hike.accessExplanation,
                icon: hike.isWarned ? "exclamationmark.octagon.fill" : "signpost.right",
                color: hike.isWarned ? .red : .secondary)
            if hike.access.status != .closed, !hike.sections.isEmpty {
                HStack(spacing: 16) {
                    if !hike.lines(.closed).isEmpty { key("Closed", MapColor.closed, dash: [6, 5]) }
                    if !hike.lines(.reroute).isEmpty { key("Reroute", MapColor.reroute, dash: []) }
                }
                .font(.subheadline)
            }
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

    /// What a line on the map means.
    private func key(_ name: String, _ color: UIColor, dash: [CGFloat]) -> some View {
        Label {
            Text(name)
        } icon: {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 2))
                path.addLine(to: CGPoint(x: 28, y: 2))
            }
            .stroke(Color(uiColor: color), style: StrokeStyle(lineWidth: 4, dash: dash))
            .frame(width: 28, height: 4)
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
