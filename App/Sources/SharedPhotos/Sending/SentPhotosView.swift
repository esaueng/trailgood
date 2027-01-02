import SwiftUI
import TrailKit

/// Under "Your data": every photo that the hiker has sent, from this or another iPhone, and the account for it.
struct SentPhotosView: View {
    /// Nil when the trails can't be read. Then they have no names.
    let edition: Edition?
    @Environment(AppModel.self) private var model

    private var sent: PhotoSending { model.sentPhotos }

    var body: some View {
        SheetPage {
            SettingsTitle(title: "Photos you sent")
            Text(
                !sent.entries.isEmpty
                    ? "What others see of your photos, or may see soon."
                    : sent.isLost
                        ? "The list on this iPhone is damaged. Our server still knows which photos you sent, but not which hikes they are from."
                        : model.hikers.isSignedIn
                            ? "You haven’t sent any photos."
                            : "You’re not signed in. You only need that to send a photo, from the page of a hike."
            )
            .foregroundStyle(.ink).padding(.top, 6).padding(.bottom, 10)
        } content: {
            if !sent.entries.isEmpty {
                SettingsList { ForEach(sent.entries) { SentPhotoRow(entry: $0, edition: edition) } }
            }
            SentPhotosNews()
            AccountBlock { sent.run(asksHowTheyStand: true) }
        }
        .onMap(MapScene())
        .task { if model.hikers.isSignedIn { sent.run(asksHowTheyStand: true) } }
    }
}

/// One that was sent, how it stands, and how to take it back.
struct SentPhotoRow: View {
    let entry: SentPhotos.Entry
    let edition: Edition?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var picture: UIImage?

    private var isUnsure: Bool { model.sentPhotos.isUnsure(entry) }
    private var isOfAnother: Bool { model.sentPhotos.isOfAnother(entry) }
    private var name: String {
        entry.trail.flatMap { edition?.outline($0)?.name }
            ?? (entry.trail == nil && !model.sentPhotos.isLost ? "From another iPhone" : "A photo")
    }
    private var short: String {
        isUnsure || (isOfAnother && entry.state != .takingBack) ? "Not known" : entry.state.short
    }

    var body: some View {
        let layout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            Color.paper.frame(width: 76, height: 76)
                .overlay {
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFill().allowsHitTesting(false)
                    } else {
                        Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(.soft)
                    }
                }
                .clipShape(.rect(cornerRadius: 16))
                .accessibilityElement(children: .ignore).accessibilityLabel("Your photo").accessibilityAddTraits(
                    .isImage
                )
                .accessibilityHidden(picture == nil)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(short).fontWeight(.semibold).foregroundStyle(.ink)
                    Text([name, entry.month.map(SentPhotoWords.month)].compactMap(\.self).joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.ink)
                    if !isUnsure {
                        Text(isOfAnother ? SentPhotoWords.ofAnother(entry.state) : entry.state.long)
                            .font(.subheadline).foregroundStyle(.soft)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine).accessibilityIdentifier("sent-photo")
                if !isUnsure, entry.state != .takingBack {
                    Button(takeBack) {
                        do { try model.sentPhotos.takeBack(entry.id) } catch {
                            model.problem = PublishWords.problem(error)
                        }
                    }
                    .buttonStyle(ChipButton()).padding(.top, 8)
                    .accessibilityLabel("\(takeBack), \(name)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .task(id: entry.id) {
            guard let file = model.sentPhotos.small(entry.id) else { return }
            picture = await PhotoPictures.shared.small(file)
        }
    }

    private var takeBack: String {
        switch entry.state {
        case .sending: "Don’t send it"
        // Others have nothing of it.
        case .refused, .notTaken: "Delete it"
        default: "Take it back"
        }
    }
}

/// Why something still waits, and what the hiker can do.
struct SentPhotosNews: View {
    /// The account isn't on the same page, which says it too.
    var saysUnfinished = false
    @Environment(AppModel.self) private var model
    @State private var asksToSignIn = false
    @State private var isSigningIn = false

    private var sent: PhotoSending { model.sentPhotos }

    var body: some View {
        Group {
            if model.hikers.isLeaving {
                if saysUnfinished { CareNotice(PublishWords.unfinished) }
            } else if sent.needsSignIn {
                CareNotice("Your sign-in has ended, so nothing can be sent or taken back. Sign in again.")
                    .accessibilityIdentifier("sign-in-again")
                Button("Sign in") { asksToSignIn = true }.buttonStyle(.outline).padding(.top, 10)
            } else {
                if sent.isWaiting {
                    SmallPrint(
                        sent.isBusy
                            ? "Our server is being asked."
                            : sent.problem == .noConnection
                                ? "Waiting for a connection." : "Our server can’t take it right now.")
                    Button(sent.isBusy ? "One moment" : "Try now") { sent.run() }.buttonStyle(ChipButton())
                        .disabled(sent.isBusy).padding(.top, 10)
                }
                if sent.needsOtherAccount {
                    CareNotice(SentPhotoWords.needsOther).accessibilityIdentifier("other-account")
                    Button("Sign in with another account") { asksToSignIn = true }.buttonStyle(.outline)
                        .padding(.top, 10)
                }
            }
        }
        .sheet(isPresented: $asksToSignIn) {
            SignInSheet(
                title: "Sign in",
                texts: ["Use the Apple Account you sent with. We ask for neither your name nor your email address."],
                isBusy: isSigningIn
            ) { signIn() }
        }
    }

    private func signIn() {
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await model.hikers.signIn()
                asksToSignIn = false
                model.hikers.run()
            } catch {
                guard let words = PublishWords.problem(error) else { return }
                asksToSignIn = false
                model.problem = words
            }
        }
    }
}
