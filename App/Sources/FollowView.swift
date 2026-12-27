import SwiftUI
import TrailKit

struct FollowView: View {
    @Bindable var session: HikeSession
    let pack: OfflinePack
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var tracking = HikeMapView.Tracking.follow
    @State private var asksToEnd = false

    var body: some View {
        let tracker = session.tracker
        HikeMapView(
            hike: session.hike, pack: pack, walked: tracker.path, showsUser: tracker.lastFix != nil,
            tracking: $tracking, insets: UIEdgeInsets(top: 150, left: 24, bottom: 220, right: 24)
        )
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) { statusPanel(tracker) }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .trailing, spacing: 12) {
                if tracker.lastFix != nil { trackingButton }
                statsPanel(tracker)
            }
            .padding(.horizontal)
        }
        .confirmationDialog("End this hike?", isPresented: $asksToEnd, titleVisibility: .visible) {
            Button("End and save", role: .destructive) { if session.end() { model.close() } }
            Button("Keep hiking", role: .cancel) {}
        }
        .sheet(isPresented: Binding { session.farAway != nil } set: { if !$0 { session.farAway = nil } }) {
            AskSheet(
                title: "You’re \(session.farAway.map(Units.far) ?? "too far") away",
                texts: ["Start the hike when you get there. Nothing is saved of this one."]
            ) {
                Button("Stop this hike") {
                    session.farAway = nil
                    model.discard(session)
                }
                .buttonStyle(.main)
                Button("Keep hiking") { session.farAway = nil }.buttonStyle(.quiet)
            }
        }
        .onChange(of: phase) { if phase != .active { session.flush() } }
        .interactiveDismissDisabled()
    }

    private func statusPanel(_ tracker: HikeTracker) -> some View {
        let status = FollowText.status(of: tracker)
        return VStack(alignment: .leading, spacing: 6) {
            Text(session.hike.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            if let issue = session.issue {
                Label(issue.text, systemImage: "location.slash.fill").font(.headline)
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings)
                }
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.title).font(.headline).accessibilityIdentifier("status")
                        if let detail = status.detail { Text(detail).font(.subheadline) }
                    }
                } icon: {
                    Image(systemName: status.icon).foregroundStyle(status.color)
                }
            }
            if tracker.isDriving {
                Label("You seem to be driving, so this isn’t counted.", systemImage: "car.fill").font(.subheadline)
            }
            if session.hike.isWarned {
                Label(
                    "\(NoticeText(session.hike).title). Follow posted signs, even off the mapped trail.",
                    systemImage: "exclamationmark.octagon.fill"
                )
                .font(.subheadline).foregroundStyle(.stop)
            }
            if let problem = session.saveProblem {
                Label(problem, systemImage: "externaldrive.badge.exclamationmark").font(.subheadline).foregroundStyle(
                    .stop)
            }
        }
        // Large text wraps: a direction must never be cut short.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal)
    }

    private var trackingButton: some View {
        Button {
            tracking = tracking == .follow ? .heading : .follow
        } label: {
            Image(
                systemName: tracking == .none
                    ? "location" : tracking == .follow ? "location.fill" : "location.north.line.fill"
            )
            .font(.title3).frame(width: 48, height: 48)
        }
        .background(.regularMaterial, in: .circle)
        .accessibilityLabel(
            tracking == .none ? "Center on me" : tracking == .follow ? "Turn the map as I turn" : "Keep north up")
    }

    private func statsPanel(_ tracker: HikeTracker) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .top) {
                stat("Hiked", Units.long(tracker.distance))
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    stat("Time", Units.time(context.date.timeIntervalSince1970 - session.recording.startedAt))
                }
                // The way back could lead through a closed part the map cannot show, so none is given.
                if !session.hike.hasUnplacedClosure {
                    stat("Back to start", tracker.backToStart.map { Units.long($0) } ?? "–")
                }
            }
            Button("End hike") { asksToEnd = true }
                .buttonStyle(.bordered).controlSize(.large).tint(.stop)
            Text("© OpenStreetMap contributors").font(.caption2).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }

    private func stat(_ name: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}
