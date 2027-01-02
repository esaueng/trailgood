import SwiftUI
import TrailKit

/// The picked photos one after the other, each exactly as others would get it: blurred, with its spot on the trail and the month. Only
/// the last one has "Send", so that nobody sends one that they haven't looked at.
struct CheckPhotosView: View {
    let photos: PhotosToSend
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var index = 0
    @State private var blurring: Blurring?
    @State private var asks: Ask?
    @State private var isSigningIn = false

    private struct Blurring: Identifiable { let id: HikePhoto.ID }
    private enum Ask: String, Identifiable {
        case first, signIn
        var id: Self { self }
    }

    private var draft: PhotosToSend.Draft? {
        photos.drafts.indices.contains(index) ? photos.drafts[index] : photos.drafts.last
    }
    private var isLast: Bool { index >= photos.drafts.count - 1 }

    var body: some View {
        // With the largest text it has no room next to the picture.
        let isInPage = textSize.isAccessibilitySize
        SheetPage(hasButtons: !isInPage) {
            PageTitle(title: photos.drafts.count == 1 ? "Your photo" : "Photo \(index + 1) of \(photos.drafts.count)")
            Text("This is what others get.").foregroundStyle(.soft).padding(.bottom, 12)
        } content: {
            if let draft {
                picture(draft)
                place(draft)
                Button("Leave this photo out") { leaveOut(draft.id) }.buttonStyle(QuietButton(color: .stop))
                    .padding(.top, 14)
            }
            if isInPage { VStack(spacing: 10) { buttons }.padding(.top, 20) }
        } buttons: {
            buttons
        }
        .onMap(MapScene())
        .task(id: draft?.id) {
            guard let draft else { return }
            await photos.prepare(draft.id)
            // The next one is there at once.
            if photos.drafts.indices.contains(index + 1) { await photos.prepare(photos.drafts[index + 1].id) }
        }
        .fullScreenCover(item: $blurring) { BlurEditor(photos: photos, id: $0.id) }
        .sheet(item: $asks) { ask in
            switch ask {
            case .first:
                FirstPhotoSheet(count: photos.drafts.count) {
                    attempt { try model.sentPhotos.agree() }
                    asks = nil
                    send()
                }
            case .signIn:
                SignInSheet(
                    title: "Sign in to send",
                    texts: [
                        "It shows our server that a photo is yours, so that only you can take it back.",
                        "We ask Apple for neither your name nor your email address, and we don’t keep your Apple Account. Nobody sees who took a photo.",
                    ], isBusy: isSigningIn
                ) { signIn() }
            }
        }
        // Nothing may lie over the warnings of a hike that begins on the watch.
        .onChange(of: model.session?.id) { if model.session != nil { (asks, blurring) = (nil, nil) } }
    }

    // MARK: The picture

    @ViewBuilder private func picture(_ draft: PhotosToSend.Draft) -> some View {
        if let problem = draft.problem {
            CareNotice(SentPhotoWords.problem(problem)).accessibilityIdentifier("cannot-send")
        } else {
            ReadyPicture(data: draft.ready?.picture) { photos.saw($0, of: draft.id) }.id(draft.id)
            if let blurs = draft.blurs {
                Text(SentPhotoWords.blurred(blurs, wasLookedAt: draft.wasLookedAt)).foregroundStyle(.ink)
                    .padding(.top, 12).accessibilityIdentifier("blurred")
                Button("Blur more, or less") { blurring = Blurring(id: draft.id) }.buttonStyle(ChipButton())
                    .padding(.top, 10).disabled(!draft.isReady)
            } else {
                Text("Looking for faces and number plates").foregroundStyle(.soft).padding(.top, 12)
            }
        }
    }

    // MARK: The spot and the month

    @ViewBuilder private func place(_ draft: PhotosToSend.Draft) -> some View {
        let count = draft.chosen.places.all.count
        GroupName("The spot")
        SpotMap(places: draft.chosen.places, at: draft.at, edition: edition)
        if count > 1 {
            Slider(
                value: Binding {
                    Double(draft.at)
                } set: {
                    photos.move(draft.id, to: Int($0.rounded()))
                }, in: 0...Double(count - 1), step: 1
            )
            .tint(.lake).frame(minHeight: 44).padding(.top, 6)
            .accessibilityLabel("The spot on the trail")
            .accessibilityValue("\(Units.spoken(Units.long(draft.place.along))) into your hike, on \(draft.place.name)")
            .accessibilityIdentifier("spot")
            Text("Move it along the trail if it isn’t right.").font(.subheadline).foregroundStyle(.soft)
        }
        SettingsList {
            FactLine("The trail", nil, draft.place.name)
            FactLine("The month", nil, SentPhotoWords.month(draft.chosen.month))
        }
        .padding(.top, 14)
        SmallPrint("Nothing else: not your name, not the day, and not the rest of your hike.")
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        if isLast {
            Text(SentPhotoWords.promise(photos.drafts.count)).font(.subheadline).foregroundStyle(.soft)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        SideBySide {
            if isLast {
                Button("Send \(SentPhotoWords.photos(photos.drafts.count))") { send() }.buttonStyle(.main)
                    .disabled(photos.offers == nil)
            } else {
                Button("Next") { go(to: index + 1) }.buttonStyle(.main).disabled(draft?.isSeen != true)
            }
        } other: {
            if index > 0 { Button("Back") { go(to: index - 1) }.buttonStyle(.outline) }
        }
    }

    private func go(to index: Int) {
        self.index = index
        model.frame.wantsTop += 1
    }

    private func leaveOut(_ id: HikePhoto.ID) {
        photos.leaveOut(id)
        if photos.drafts.isEmpty { return model.frame.close() }
        go(to: min(index, photos.drafts.count - 1))
    }

    // MARK: Sending

    /// First the yes, then the account, and only then it goes.
    private func send() {
        guard model.sentPhotos.isAgreed else { return asks = .first }
        guard model.sentPhotos.isSignedIn else { return asks = .signIn }
        // One can have been removed meanwhile, such as with its hike.
        let there = Set((model.photos.of(photos.hike) ?? []).map(\.id))
        guard let offers = photos.offers?.filter({ there.contains($0.of) }) else { return }
        attempt {
            try model.sentPhotos.send(offers)
            model.frame.close()
        }
    }

    private func signIn() {
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await model.hikers.signIn()
                asks = nil
                send()
            } catch {
                guard let words = PublishWords.problem(error) else { return }
                asks = nil
                model.problem = words
            }
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { model.problem = PublishWords.problem(error) }
    }
}

/// The very bytes that would go.
private struct ReadyPicture: View {
    let data: Data?
    /// It is on the screen.
    let onShow: (Data) -> Void
    @State private var read: (data: Data, picture: UIImage)?

    /// Never one from before the last change.
    private var picture: UIImage? { read?.data == data ? read?.picture : nil }

    var body: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 18))
            } else {
                Color.mist.frame(height: 240).overlay { ProgressView() }.clipShape(.rect(cornerRadius: 18))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 460)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(picture == nil ? "The photo isn’t ready yet" : "The photo as others get it")
        .accessibilityAddTraits(.isImage).accessibilityIdentifier("ready-photo")
        .task(id: data) {
            guard let data, let new = await Self.read(data), !Task.isCancelled else { return }
            read = (data, new)
            onShow(data)
        }
    }

    @concurrent
    static func read(_ data: Data) async -> UIImage? { UIImage(data: data)?.preparingForDisplay() }
}

/// Before the first photo ever goes: all that the hiker has to know and say yes to, with the number `HikerPhotos.asked`.
struct FirstPhotoSheet: View {
    let count: Int
    let agree: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showsMore = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Before your first photo").font(.figure).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                ForEach(SentPhotoWords.question, id: \.text) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Sign(name: line.sign)
                        Text(line.text).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if showsMore {
                    SettingsList { ForEach(SentPhotoWords.more, id: \.name) { FactLine($0.name, nil, $0.text) } }
                } else {
                    Button("How this works") { showsMore = true }.buttonStyle(ChipButton())
                }
                SettingsList { AwayLine("The rules for photos", "Opens on trailgood.app.", to: HikerPhotos.rules) }
                Text(SentPhotoWords.promise(count)).fontWeight(.semibold).foregroundStyle(.ink).padding(.top, 4)
                    .accessibilityIdentifier("promise")
                VStack(spacing: 8) {
                    Button("Yes, send \(SentPhotoWords.photos(count))", action: agree).buttonStyle(.main)
                    Button("Not now") { dismiss() }.buttonStyle(.quiet)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        }
        // So that no words scroll under the handle.
        .padding(.top, 20)
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.paper)
    }

    /// Next to the largest text there is no room for it.
    private struct Sign: View {
        let name: String
        @Environment(\.dynamicTypeSize) private var textSize

        var body: some View {
            if !textSize.isAccessibilitySize {
                Image(systemName: name).font(.system(size: 18, weight: .semibold)).foregroundStyle(.lake)
                    .frame(width: 26).accessibilityHidden(true)
            }
        }
    }
}
