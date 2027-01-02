import CoreLocation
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
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    @State private var ask: Ask?
    /// Finds the hiker, and then starts.
    @State private var starting: Task<Void, Never>?

    var body: some View {
        Group {
            if hike.access.status == .closed {
                findAnother
            } else if hike.isOutline {
                // For the moment until all of it is read. The same buttons as after it, so that nothing jumps.
                Group {
                    if hike.isShut {
                        SideBySide {
                            findAnother
                        } other: {
                            startButton.buttonStyle(.outline)
                        }
                    } else {
                        SideBySide {
                            startButton.buttonStyle(.main)
                        } other: {
                            directions
                        }
                    }
                }
                .disabled(true)
            } else if let away, away <= Hike.there {
                startButton.buttonStyle(MainButton(isBusy: starting != nil))
            } else if hike.givesDirections {
                SideBySide {
                    startButton.buttonStyle(MainButton(isBusy: starting != nil))
                } other: {
                    directions
                }
            } else {
                SideBySide {
                    findAnother
                } other: {
                    startButton.buttonStyle(.outline)
                }
            }
        }
        // Nothing starts once the hiker has gone back.
        .onDisappear { starting?.cancel() }
        // From the row at the trailhead. It asks all that it asks here.
        .onChange(of: hike.isOutline, initial: true) {
            guard !hike.isOutline, model.frame.startsAtOnce == hike.id else { return }
            model.frame.startsAtOnce = nil
            if !hike.isShut { start() }
        }
        .sheet(item: $ask) { sheet($0) }
    }

    private var findAnother: some View {
        Button("Find another trail") { model.frame.show(.find, []) }.buttonStyle(.main)
    }

    private var directions: some View {
        Button("Directions", action: drive).buttonStyle(.outline).accessibilityLabel(hike.toWhere)
    }

    private var away: Double? { model.whereabouts.place.map(hike.distance) }

    private var startButton: some View {
        Button(starting == nil ? "Start hike" : "Finding you") { start() }
            // iOS 27 still finds this one on a page under another, hidden or not. There it would start the wrong hike.
            .disabled(starting != nil || !isOpen)
    }

    private func drive() { hike.drive(from: model.whereabouts.place) }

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
        let hasToAsk = await PermissionSheet.hasToAsk()
        if Task.isCancelled { return }
        if hasToAsk {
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
            AskSheet(.tooFar(away)) {
                if hike.givesDirections {
                    Button(hike.toWhere) {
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
            AskSheet(.warned(notice)) {
                Button("Start hike") { after(askAboutTheMap) }.buttonStyle(.main)
                notNow
            }
        case .noMap:
            NoMapSheet(missing: missing) {
                self.ask = nil
            } start: {
                after(askForPermission)
            }
        case .permission:
            PermissionSheet(
                title: "We warn you when you leave the trail",
                text:
                    "And when you come near a closed part. For that, TrailGood needs your location and has to be allowed to notify you."
            ) {
                self.ask = nil
                allowAndStart()
            } notNow: {
                self.ask = nil
            }
        }
    }

    private var notNow: some View { Button("Not now") { ask = nil }.buttonStyle(.quiet) }
}

/// The map of where the hike is isn't on this iPhone. On the trail it's too late.
struct NoMapSheet: View {
    let missing: [RegionMap]
    let close: () -> Void
    let start: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        // Nothing was asked for yet, or it is on its way.
        let wanted = missing.filter { model.maps.state(of: $0) == .none }
        AskSheet(
            title: wanted.isEmpty ? "The map isn’t here yet" : "The map isn’t on this iPhone yet",
            texts: [
                "Without it you see the trail and where you are, but no paths, small roads or streams around it.",
                "You can’t get it during the hike.",
            ]
        ) {
            if wanted.isEmpty {
                Button("Wait for the map", action: close).buttonStyle(.main)
            } else {
                Button("Get the map, \(Units.size(wanted.reduce(0) { $0 + $1.bytesToGet }))") {
                    close()
                    for map in wanted { model.maps.get(map) }
                }
                .buttonStyle(.main)
            }
            Button("Start without it", action: start).buttonStyle(.quiet)
        }
    }
}

/// Says why before iOS asks, the first time.
struct PermissionSheet: View {
    let title: String
    let text: String
    let allow: () -> Void
    let notNow: () -> Void

    var body: some View {
        AskSheet(
            title: title,
            texts: [
                text,
                "Your hike is saved on this iPhone, on your Apple Watch if you have one, and in their backups. TrailGood sends nothing of it anywhere else unless you tap “Send”.",
            ]
        ) {
            Button("Allow and start", action: allow).buttonStyle(.main)
            Button("Not now", action: notNow).buttonStyle(.quiet)
        }
    }

    /// Whether iOS will still ask for the location or the notifications.
    static func hasToAsk() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return CLLocationManager().authorizationStatus == .notDetermined
            || settings.authorizationStatus == .notDetermined
    }
}
