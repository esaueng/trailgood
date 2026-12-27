import CoreLocation
import MapKit
import SwiftUI
import TrailKit
import UserNotifications

/// The buttons to get to a hike and to start it, with what has to be asked first.
struct StartDock: View {
    private enum Ask: String, Identifiable {
        case far, warned, noMap, permission
        var id: Self { self }
    }

    let hike: Hike
    let notice: NoticeText
    /// Whose maps show it.
    let regions: Set<Region.ID>
    let findAnother: () -> Void
    @Environment(AppModel.self) private var model
    @State private var ask: Ask?
    /// Finds the hiker, and then starts.
    @State private var starting: Task<Void, Never>?

    private var toWhere: String { "Directions to the \(hike.parking.isEmpty ? "start" : "parking")" }

    var body: some View {
        Dock {
            if hike.access.status == .closed {
                Button("Find another trail", action: findAnother).buttonStyle(.main)
            } else if hike.isOutline {
                // For the moment until all of it is read. The same buttons as after it, so that nothing jumps.
                Group {
                    Button(hike.isShut ? "Find another trail" : "Directions", action: findAnother).buttonStyle(.main)
                    startButton.buttonStyle(QuietButton(color: starting == nil ? .lake : .ink))
                }
                .disabled(true)
            } else if let away, away <= HikeView.there {
                startButton.buttonStyle(MainButton(isBusy: starting != nil))
            } else {
                if hike.givesDirections {
                    Button(toWhere, action: drive).buttonStyle(.main)
                } else {
                    Button("Find another trail", action: findAnother).buttonStyle(.main)
                }
                startButton.buttonStyle(QuietButton(color: starting == nil ? .lake : .ink))
            }
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { starting?.cancel() }
        .sheet(item: $ask) { sheet($0) }
    }

    private var away: Double? { model.whereabouts.place.map(hike.distance) }

    private var startButton: some View {
        Button(starting == nil ? "Start hike" : "Finding you") { start() }.disabled(starting != nil)
    }

    /// Opens Apple Maps, which needs a connection.
    private func drive() {
        let parking = hike.parking(from: model.whereabouts.place)
        guard let end = parking?.coordinate ?? hike.start else { return }
        let item = MKMapItem(location: CLLocation(latitude: end.latitude, longitude: end.longitude), address: nil)
        item.name = parking?.name ?? (parking == nil ? hike.name : "Parking for \(hike.name)")
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    /// One thing after the other, and nothing more once the hiker has gone back.
    private func run(_ steps: @escaping () async -> Void) {
        guard starting == nil else { return }
        starting = Task {
            await steps()
            starting = nil
        }
    }

    private func start() {
        run {
            await model.whereabouts.look(for: hike)
            if Task.isCancelled { return }
            if isTooFar { ask = .far } else if notice.asksFirst { ask = .warned } else { await askAboutTheMap() }
        }
    }

    private var missing: [RegionMap] { model.maps.missing(regions) }

    /// Once, right before the hike: on the trail it's too late.
    private func askAboutTheMap() async {
        if missing.isEmpty { await askForPermission() } else { ask = .noMap }
    }

    /// The next question comes in the same place, once this one is gone.
    private func after(_ steps: @escaping () async -> Void) {
        ask = nil
        run {
            try? await Task.sleep(for: .milliseconds(400))
            await steps()
        }
    }

    /// Nothing is recorded from home.
    private var isTooFar: Bool { model.whereabouts.isTooFar(from: hike) == true }

    /// Says why before iOS asks, the first time.
    private func askForPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if Task.isCancelled { return }
        if CLLocationManager().authorizationStatus == .notDetermined || settings.authorizationStatus == .notDetermined {
            ask = .permission
        } else {
            await begin()
        }
    }

    /// After the hiker has said that iOS may ask.
    private func allowAndStart() {
        run {
            // When only the notifications were left to ask for, the app has just looked.
            if !Whereabouts.isAllowed { await model.whereabouts.look(for: hike, asking: true) }
            await begin()
        }
    }

    /// Looks at the distance once more: the hiker can have been found while a question was open.
    private func begin() async {
        if Task.isCancelled { return }
        if isTooFar { ask = .far } else { await model.start(hike) }
    }

    @ViewBuilder private func sheet(_ ask: Ask) -> some View {
        switch ask {
        case .far:
            AskSheet(
                title: "You’re \(away.map(Units.far) ?? "too far") away",
                texts: ["Start the hike when you get there."]
            ) {
                if hike.givesDirections {
                    Button(toWhere) {
                        self.ask = nil
                        drive()
                    }
                    .buttonStyle(.main)
                    notNow
                } else {
                    Button("Not now") { self.ask = nil }.buttonStyle(.main)
                }
            }
        case .warned:
            AskSheet(
                title: notice.title, texts: [notice.text, "Posted signs come first, even off the trail on the map."]
            ) {
                Button("Start hike") { after(askAboutTheMap) }.buttonStyle(.main)
                notNow
            }
        case .noMap:
            // Nothing was asked for yet, or it is on its way.
            let wanted = missing.filter { model.maps.state(of: $0) == .none }
            AskSheet(
                title: wanted.isEmpty ? "The map isn’t here yet" : "The map isn’t on this iPhone yet",
                texts: [
                    "Without it you see the trail and where you are, but no paths, small roads or streams around it.",
                    "You can’t get it on the way where there’s no signal.",
                ]
            ) {
                if wanted.isEmpty {
                    Button("Wait for the map") { self.ask = nil }.buttonStyle(.main)
                } else {
                    Button("Get the map, \(Units.size(wanted.reduce(0) { $0 + $1.region.mapBytes }))") {
                        self.ask = nil
                        for map in wanted { model.maps.get(map) }
                    }
                    .buttonStyle(.main)
                }
                Button("Start without it") { after(askForPermission) }.buttonStyle(.quiet)
            }
        case .permission:
            AskSheet(
                title: "We warn you when you leave the trail",
                texts: [
                    "And when you come near a closed part. For that, TrailGood needs your location and has to be allowed to notify you.",
                    "Your hike is saved on this iPhone and in its backups. TrailGood never sends it anywhere.",
                ]
            ) {
                Button("Allow and start") {
                    self.ask = nil
                    allowAndStart()
                }
                .buttonStyle(.main)
                notNow
            }
        }
    }

    private var notNow: some View { Button("Not now") { ask = nil }.buttonStyle(.quiet) }
}
