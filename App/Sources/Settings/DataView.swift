import CoreLocation
import SwiftUI
import TrailKit

/// What is on this iPhone, what leaves it and who sees that, and everything to take along or delete. The privacy policy in
/// `site/public/privacy.html` says the same, so change both.
struct DataView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var location = CLLocationManager().authorizationStatus
    @State private var export: Export?
    @State private var isSaving = false
    @State private var asksToDelete = false
    @State private var isDeleting = false
    /// What came of saving or deleting.
    @State private var result: String?

    private struct Export: Identifiable {
        let id = UUID()
        let made: HikeStore.Export
    }

    var body: some View {
        let hikes = model.recordings.count
        let sent = model.sending.states.values.count { $0 == .sent }
        SheetPage {
            SettingsTitle(title: "Your data")
            Text(
                hikes == 0
                    ? "There are no hikes on this iPhone yet. \(promise)"
                    : "Your \(hikes == 1 ? "hike is" : "\(hikes) hikes are") on this iPhone, and TrailGood gives \(hikes == 1 ? "it" : "them") to nobody else unless you share or send one. \(promise)"
            )
            .foregroundStyle(.ink).padding(.top, 6)
        } content: {
            GroupName("What is on this iPhone")
            SettingsList {
                FactLine("Hikes", "\(hikes)", "Where you walked and when, and your breaks.")
                if let total = model.photos.total {
                    FactLine(
                        "Photos", PhotoWords.total(total),
                        "Smaller copies of those you added to a hike. Each has only the picture, and beside it when and where on the hike it was. \(model.sentPhotos.isOffered ? "Others get one only if you send it." : "TrailGood sends them nowhere.")"
                    )
                }
                if model.hasReadRoutes {
                    FactLine("Routes", "\(model.routes.count)", "One that you made of a hike has the line you walked.")
                }
                FactLine(
                    "Your pace", Units.speed(model.paces.pace.level), "Learned only from the hikes here, or set by you."
                )
                FactLine(
                    "Trails, closures, weather and maps", nil,
                    "The same for everyone. Which maps you have is only known here, and your favorites only here and on your Apple Watch."
                )
            }
            GroupName("What leaves this iPhone")
            SettingsList {
                FactLine(
                    "Getting trails, closures and weather", nil,
                    "They come from data.trailgood.app, our own server, and always for all of Michigan. So nobody learns from that where you hike."
                )
                FactLine(
                    "Getting maps", nil,
                    "They come from the same server, which sees the region a map is of. For an Apple Watch this iPhone gets smaller ones by itself, of every region. So nobody learns from those where you hike, only that you have a watch."
                )
                FactLine(
                    "Helping the map", sent == 0 ? nil : "\(sent) sent",
                    "Only when you tap “Send” on a hike: its line without both ends, and nothing that says it’s yours. A person looks at it, and it’s never published. You can take it back on the page of the hike."
                )
                if model.hikers.isOffered {
                    FactLine(
                        "Publishing a route", nil,
                        "Only when you tap “Publish”: its name, its length and its line. For that you sign in with Apple, without your name and your email address. Nobody sees who published it."
                    )
                    FactLine(
                        "Routes from hikers", nil,
                        "Every iPhone gets the whole list, about once a day. So nobody learns which of them you look at."
                    )
                }
                if model.trailPhotos.isOffered {
                    FactLine(
                        "Photos from hikers", TrailPhotos.areWanted.value ? nil : "Off",
                        "Your iPhone gets the whole list, about once a day, and the newest photos of each region whose map you have. So our server learns the regions, and not which trail or photo you look at. A report says which photo and why, and not who you are."
                    )
                }
                if model.sentPhotos.isOffered {
                    FactLine(
                        "Showing photos to other hikers", nil,
                        "Only when you tap “Send”: the picture with its blurs, the trail, a spot on it and the month. A computer model at \(SentPhotoWords.allCompanies) checks it, and then a person at TrailGood looks at it. You sign in with Apple for that, and nobody sees who took it."
                    )
                }
                FactLine(
                    "What our server sees", nil,
                    "The IP address of your connection and which file it gets. Of your hikes it gets only what you send. Cloudflare runs it for us, and keeps a list of some of these requests for about a month."
                )
                FactLine(
                    "What you share", nil,
                    "The link to a trail says only which trail it is. The file of a hike shows where you walked, and when if you add that. The file of a route has only its name and its line. You choose who gets it."
                )
                FactLine(
                    "Directions", nil, "Apple Maps gets the place of the parking or the start when you tap it.")
                FactLine(
                    "Your Apple Watch", nil,
                    "If you have one, your favorites, your routes and a hike under way are on both. The two send them straight to each other, and not over our server. During a hike your iPhone also shows the heart rate your watch measures, and keeps none of it."
                )
                FactLine(
                    "Your hikes in Apple Health", model.health.isOn ? "On" : "Off", "It keeps its own copy of them.")
                FactLine(
                    "Your heart rate from Apple Health", model.hearts.isOn ? "On" : "Off",
                    "Read only to show it with a hike. TrailGood keeps none of it and gives it to nobody.")
                FactLine(
                    "Backups", nil,
                    "Your hikes, their photos, your routes and settings are part of the backups of this iPhone, if you make any. The maps are not."
                )
            }
            GroupName("Your location")
            SettingsList {
                AwayLine(
                    locationName, "Change it in the settings of your iPhone.", to: UIApplication.openSettingsURLString)
            }
            SmallPrint(
                "It is used for the trails near you, and to follow, warn and record during a hike. Only your own Apple Watch gets it too, during a hike."
            )
            GroupName("Take along or delete")
            SettingsList {
                if hikes > 0 {
                    ActionLine(
                        isSaving ? "Making the files" : "Save all hikes as files",
                        "Each hike is a GPX file. Other hiking apps can open it."
                            + (model.photos.total?.count ?? 0 > 0 ? " Your photos aren’t in it." : "")
                    ) { Task { await save() } }
                    .disabled(isSaving || isDeleting)
                    ActionLine(isDeleting ? "Deleting" : "Delete all hikes", color: .stop) { ask() }
                        .disabled(isSaving || isDeleting)
                } else {
                    FactLine("There are no hikes to save or delete.")
                }
            }
            if let result {
                Text(result).fontWeight(.semibold).foregroundStyle(.ink).padding(.top, 10)
                    .accessibilityIdentifier("data-result")
            }
            if model.hikers.isOffered {
                SettingsList {
                    PageLine(
                        "Published routes",
                        model.hikers.mine.isEmpty ? nil : model.hikers.mine.count.formatted(), page: .published)
                }
                .padding(.top, 14)
            }
            if model.sentPhotos.isOffered {
                SettingsList {
                    PageLine(
                        "Photos you sent",
                        model.sentPhotos.entries.isEmpty ? nil : model.sentPhotos.entries.count.formatted(),
                        page: .sentPhotos)
                }
                .padding(.top, 14)
            }
            SmallPrint(
                "A single hike or route has its own “Delete” on its page. To delete everything, delete the app. What is in Apple Health stays there."
                    + (model.hikers.isOffered
                        ? " What you published\(model.sentPhotos.isOffered ? " or sent" : "") stays on our server, until you take it back or delete your account."
                        : "")
            )
            SettingsList { AwayLine("Privacy policy", "Opens on trailgood.app.", to: "https://trailgood.app/privacy") }
                .padding(.top, 14)
        }
        .onMap(MapScene())
        .onChange(of: phase) { location = CLLocationManager().authorizationStatus }
        .task { await model.hurryRoutes() }
        .task { await model.photos.count() }
        .sheet(item: $export) { export in
            AskSheet(title: "Save all hikes", texts: [export.made.text]) {
                if !export.made.files.isEmpty {
                    ShareLink(items: export.made.files) { Text("Save or share the files") }.buttonStyle(.main)
                }
                Button("Done") { self.export = nil }.buttonStyle(.quiet)
            }
        }
        .sheet(isPresented: $asksToDelete) { question }
    }

    private var promise: String {
        model.hikers.isOffered
            ? "No ads, no tracking, and an account only if you publish a route\(model.sentPhotos.isOffered ? " or send a photo" : "")."
            : "No account, no ads, no tracking."
    }

    private var locationName: String {
        switch location {
        case .authorizedWhenInUse, .authorizedAlways: "Allowed while you use TrailGood"
        case .notDetermined: "Not asked yet"
        default: "Not allowed"
        }
    }

    private func save() async {
        (isSaving, result) = (true, nil)
        defer { isSaving = false }
        do {
            export = Export(made: try await model.exportHikes())
        } catch {
            result = "The files couldn’t be made. \(error.localizedDescription)"
        }
    }

    // MARK: Deleting

    /// Some photos can have come in since the page was opened, and the question says how many go too.
    private func ask() {
        Task {
            await model.photos.count()
            asksToDelete = true
        }
    }

    private var question: some View {
        let hikes = model.recordings
        let inHealth = hikes.filter { $0.healthWorkout != nil }
        // While TrailGood may not add anything there, it can't remove anything either.
        let canTry = !inHealth.isEmpty && model.health.access == .allowed
        let what = hikes.count == 1 ? "1 hike" : "All \(hikes.count) hikes"
        return AskSheet(
            title: "Delete all hikes?",
            texts: [
                "\(what), and what your pace has learned from \(hikes.count == 1 ? "it" : "them"). Your routes stay, also those you made of a hike. You can’t undo this."
            ]
                + (inHealth.isEmpty
                    ? []
                    : [
                        canTry
                            ? "\(inHealth.count == 1 ? "1 is" : "\(inHealth.count) are") in Apple Health too. Remove \(inHealth.count == 1 ? "it" : "them") there as well? If that doesn’t work from your iPhone, TrailGood tells you."
                            : "\(inHealth.count == 1 ? "1 is" : "\(inHealth.count) are") in Apple Health too, and \(inHealth.count == 1 ? "stays" : "stay") there. You can delete \(inHealth.count == 1 ? "it" : "them") in the Health app."
                    ])
                + [
                    PhotoWords.beforeDeleting(model.photos.total?.count ?? 0, ofAllHikes: true),
                    model.sentPhotos.textBeforeDeleting(model.sentPhotos.entries.filter { $0.hike != nil }),
                    model.sending.textBeforeDeleting(hikes),
                ].compactMap(\.self)
        ) {
            if canTry {
                Button("Delete here and in Apple Health") { delete(alsoFromHealth: true) }
                    .buttonStyle(OutlineButton(color: .stop))
            }
            Button(canTry ? "Delete only here" : "Delete") { delete(alsoFromHealth: false) }
                .buttonStyle(OutlineButton(color: .stop))
            Button("Keep them") { asksToDelete = false }.buttonStyle(.main)
        }
    }

    private func delete(alsoFromHealth: Bool) {
        (asksToDelete, isDeleting, result) = (false, true, nil)
        Task {
            result = await model.deleteAllHikes(alsoFromHealth: alsoFromHealth).text
            await model.photos.count()
            isDeleting = false
        }
    }
}
