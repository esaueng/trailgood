import SwiftUI
import TrailKit

/// Under "Your data": all that the hiker has published, and the account for it.
struct PublishedView: View {
    private enum Ask: String, Identifiable {
        case signIn, delete
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var ask: Ask?
    @State private var isBusy = false
    /// What came of it.
    @State private var result: String?

    private var routes: HikerRoutes { model.hikers }

    var body: some View {
        SheetPage {
            SettingsTitle(title: "Published routes")
            Text(
                routes.mine.isEmpty
                    ? routes.isSignedIn
                        ? "You haven’t published any routes."
                        : "You’re not signed in. You only need that to publish a route, from its page."
                    : "What others get of your routes, or may get soon."
            )
            .foregroundStyle(.ink).padding(.top, 6).padding(.bottom, 10)
        } content: {
            if !routes.mine.isEmpty {
                SettingsList { ForEach(routes.mine) { row($0) } }
            }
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
                    ActionLine("Sign in", "To see and take back what you published from another iPhone.") {
                        ask = .signIn
                    }
                    .disabled(isBusy)
                }
                ActionLine(
                    isBusy ? "One moment" : "Delete your account", "Everything you published goes with it.",
                    color: .stop
                ) { ask = .delete }
                .disabled(isBusy)
            }
            SmallPrint(
                "We know your account only by a number that we make from what Apple tells us. We have neither your name nor your email address."
            )
        }
        .onMap(MapScene())
        .task { if routes.isSignedIn { routes.run(.standing) } }
        .sheet(item: $ask) { ask in
            switch ask {
            case .signIn:
                SignInSheet(
                    title: "Sign in",
                    texts: [
                        "Use the Apple Account you published with. We ask for neither your name nor your email address."
                    ],
                    isBusy: isBusy
                ) { signIn() }
            case .delete:
                SignInSheet(
                    title: "Delete your account?",
                    texts: [
                        "All routes you published, or that still wait, are deleted from our server, and go from other iPhones with their next look for new trails. Whoever has saved a copy keeps it. Your own routes stay on this iPhone.",
                        "You can’t undo this. To show that it’s you, sign in once more.",
                    ], isBusy: isBusy
                ) { delete() }
            }
        }
    }

    @ViewBuilder private func row(_ entry: OfferedRoutes.Entry) -> some View {
        let name = entry.name.isEmpty ? "A route without its name" : entry.name
        if let route = entry.route, model.routes.contains(where: { $0.id == route }) {
            PageLine(name, routes.short(entry), page: .publish(route), at: .half)
        } else if routes.isLeaving {
            FactLine(name, routes.short(entry))
        } else if entry.state == .takingBack {
            FactLine(name, entry.state.short, "It may still be there until this has worked.")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                FactLine(name, entry.state.short, entry.state.why ?? "The route isn’t on this iPhone any more.")
                Button("Take it back") {
                    do { try routes.takeBack(entry.id) } catch { model.problem = PublishWords.problem(error) }
                }
                .buttonStyle(ChipButton()).padding(.horizontal, 16).padding(.bottom, 12)
                .accessibilityLabel("Take \(name) back")
            }
        }
    }

    private func signIn() {
        attempt {
            try await routes.signIn()
            routes.run(.standing)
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
                result = routes.isLeaving ? nil : words
            }
        }
    }
}
