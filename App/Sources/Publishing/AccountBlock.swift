import SwiftUI
import TrailKit

/// The account for all that others get from the hiker, routes and photos alike: signing in again, and deleting it.
struct AccountBlock: View {
    private enum Ask: String, Identifiable {
        case signIn, delete
        var id: Self { self }
    }

    /// The hiker has signed in.
    let onSignIn: () -> Void
    @Environment(AppModel.self) private var model
    @State private var ask: Ask?
    @State private var isBusy = false
    /// What came of it.
    @State private var result: String?

    private var routes: HikerRoutes { model.hikers }
    private var hasPhotos: Bool { model.sentPhotos.isOffered }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Also after the hike that has stopped it, and when TrailGood was closed meanwhile.
            if routes.isLeaving, !isBusy {
                CareNotice(PublishWords.unfinished).padding(.top, 14).accessibilityIdentifier("account-unfinished")
            }
            if let result {
                Text(result).fontWeight(.semibold).foregroundStyle(.ink).padding(.top, 14)
                    .accessibilityIdentifier("account-result")
            }
            GroupName("Your account")
            SettingsList {
                if !routes.isSignedIn {
                    ActionLine(
                        "Sign in",
                        hasPhotos
                            ? "To see and take back what you published or sent from another iPhone."
                            : "To see and take back what you published from another iPhone."
                    ) { ask = .signIn }
                    .disabled(isBusy)
                } else if routes.needsOtherAccount {
                    ActionLine(
                        "Sign in with another account",
                        "A route you took back waits for the Apple Account you published it with."
                    ) { ask = .signIn }
                    .disabled(isBusy)
                }
                ActionLine(
                    isBusy ? "One moment" : "Delete your account",
                    hasPhotos
                        ? "All routes you published and photos you sent with it go too."
                        : "Everything you published with it goes too.", color: .stop
                ) { ask = .delete }
                .disabled(isBusy)
            }
            SmallPrint(
                "We know your account only by a number that we make from what Apple tells us. We have neither your name nor your email address."
            )
        }
        .sheet(item: $ask) { ask in
            switch ask {
            case .signIn:
                SignInSheet(
                    title: "Sign in",
                    texts: [
                        "Use the Apple Account you \(hasPhotos ? "published or sent" : "published") with. We ask for neither your name nor your email address."
                    ],
                    isBusy: isBusy
                ) { signIn() }
            case .delete:
                SignInSheet(
                    title: "Delete your account?",
                    texts: [
                        "All routes you published with it, or that still wait, are deleted from our server, and go from other iPhones with their next look for new trails. Whoever has saved a copy keeps it. Your own routes stay on this iPhone."
                    ]
                        + (hasPhotos
                            ? [
                                "The same goes for all photos you sent with it. Only when one may be against the law can we keep it, together with the others. Your own photos stay on this iPhone."
                            ] : [])
                        + ["You can’t undo this. To show that it’s you, sign in once more."], isBusy: isBusy
                ) { delete() }
            }
        }
    }

    private func signIn() {
        attempt {
            try await routes.signIn()
            onSignIn()
            return nil
        }
    }

    private func delete() {
        attempt { try await routes.deleteAccount() ? "Your account is deleted." : PublishWords.endAtApple }
    }

    private func attempt(_ act: @escaping () async throws -> String?) {
        (isBusy, result) = (true, nil)
        Task {
            defer { isBusy = false }
            do {
                result = try await act()
                ask = nil
            } catch {
                // Closing Apple's sheet is no trouble.
                guard let words = PublishWords.problem(error) else { return }
                ask = nil
                // The notice says it, and more than that nobody knows.
                result = routes.isLeaving && !(error is HikerRoutes.AnotherAccount) ? nil : words
            }
        }
    }
}
