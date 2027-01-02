import AuthenticationServices
import SwiftUI
import TrailKit

/// Offers a route of the hiker's own to others: on the map and in the list exactly what they get, or why it can't be published. The same
/// page says what became of it, and takes it back. The privacy policy says the same, so change both.
struct PublishView: View {
    let plan: RoutePlan
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var made: Made?
    @State private var asksToSignIn = false
    @State private var isSigningIn = false

    private struct Made {
        var offer: RouteOffer
        var route: Route
        var edition: Int
    }
    private struct Wish: Equatable {
        var route: Route
        var edition: Int
    }

    private var routes: HikerRoutes { model.hikers }
    private var entry: OfferedRoutes.Entry? { routes.entry(of: plan.id) }
    private var state: OfferedRoutes.State? { entry?.state }
    /// It can be published, for the first time or again.
    private var isOpen: Bool {
        switch state {
        case nil, .refused, .notTaken: true
        default: false
        }
    }
    /// What others would get now. Nothing else is ever sent.
    private var offer: RouteOffer? {
        made.flatMap { $0.route == plan.route && $0.edition == edition.number ? $0.offer : nil }
    }
    /// Deleting the account didn't finish. Until it has, nobody knows what is still there.
    private var isUnsure: Bool { routes.isLeaving && !isOpen }
    /// Only that one can say how it stands, and take it back.
    private var needsOther: Bool { !isOpen && entry.map(routes.isOfAnother) == true }
    /// It is from before TrailGood kept with which account it was published, and the account of now doesn't say that it has it.
    private var isOfUnknown: Bool { !isOpen && entry?.isOfUnknown == true }
    private var needsSignIn: Bool { !routes.isSignedIn && [.sending, .takingBack].contains(state) }

    var body: some View {
        // What is there, or would be.
        let shown = isOpen ? offer?.route : entry?.published
        let line = isOpen ? offer?.places : entry?.published?.route?.line
        // With the largest text it has no room next to the map.
        let isInPage = textSize.isAccessibilitySize && isOpen
        SheetPage(hasButtons: !isInPage && !isUnsure) {
            PageTitle(
                title: isOpen ? "Publish this route" : "Your published route", text: shown?.name ?? plan.route.name)
            news.padding(.top, 10).padding(.bottom, 16)
        } content: {
            if let shown { what(shown) }
            facts
            if isInPage { publish.padding(.top, 24) }
        } buttons: {
            if isOpen { publish } else if !isUnsure { buttons }
        }
        .onMap(
            MapScene(trails: nil, parting: .init(goes: line.map { [$0] } ?? []), label: "Map of what others get"),
            MapArea(around: plan.route.line).map(MapCamera.around) ?? .free
        )
        .task(id: Wish(route: plan.route, edition: edition.number)) {
            let offer = await edition.offer(plan)
            if !Task.isCancelled { made = Made(offer: offer, route: plan.route, edition: edition.number) }
        }
        // What became of it is asked when somebody wants to know.
        .task { if let state, !state.isOver, state != .sending, !needsOther { routes.run(.standing) } }
        .sheet(isPresented: $asksToSignIn) {
            if needsOther || isOfUnknown {
                SignInSheet(
                    title: signInAsAuthor,
                    texts: [
                        "Use the Apple Account you published it with. We ask for neither your name nor your email address."
                    ], isBusy: isSigningIn
                ) { signIn() }
            } else {
                SignInSheet(isBusy: isSigningIn) { signIn() }
            }
        }
    }

    // MARK: At the top

    private var whyNot: String {
        let why = state?.why ?? ""
        return if case .refused = state { "We didn’t use it. \(why)" } else { why }
    }

    @ViewBuilder private var news: some View {
        switch state {
        case _ where isUnsure:
            Standing(
                title: "Not known whether it’s there",
                text:
                    "Deleting your account didn’t finish. Delete it once more: in Settings, under “Your data” and “Published routes”."
            )
        case let state? where needsOther:
            Standing(
                title: state == .takingBack ? "Waiting for another account" : "Not known whether it’s there",
                text: PublishWords.ofAnother(state))
        case _ where isOfUnknown:
            Standing(title: "Not known whether it’s there", text: PublishWords.ofUnknown)
        case nil: problem
        case .refused, .notTaken:
            VStack(alignment: .leading, spacing: 0) {
                CareNotice(whyNot)
                problem
            }
        case .waiting:
            Standing(
                title: "Waiting for a person",
                text: "Somebody at TrailGood looks at it before others get it. That can take a few days.")
        case .published:
            VStack(alignment: .leading, spacing: 10) {
                Standing(
                    title: "Published. Thank you",
                    text: "Other hikers get it within about a day. You can take it back at any time.")
                if let offer, let published = entry?.published, hasChanged(published, offer) {
                    Text(
                        "You have changed it since. Others have it as it was. To change that, take it back and publish it again."
                    )
                    .foregroundStyle(.ink)
                }
            }
        case .sending, .takingBack:
            Standing(title: needsSignIn ? "Sign in again" : waitingTitle, text: waitingText)
        }
    }

    private func hasChanged(_ published: PublishedRoute, _ offer: RouteOffer) -> Bool {
        (published.name, published.line) != (offer.route.name, offer.route.line)
    }

    private var waitingTitle: String {
        if routes.isBusy { return state == .sending ? "Sending" : "Taking it back" }
        if routes.problem == .noConnection { return "Waiting for a connection" }
        return state == .sending ? "Not sent yet" : "Taking it back"
    }

    private var waitingText: String {
        if needsSignIn {
            return state == .sending
                ? "It hasn’t been sent, as your sign-in has ended."
                : "It may still be there until you sign in again, as your sign-in has ended."
        }
        let again = "While it’s open, TrailGood tries again about once a minute, but never during a hike."
        return state == .sending ? again : "It may still be there until this has worked. \(again)"
    }

    /// Why it can't be published.
    @ViewBuilder private var problem: some View {
        if let problem = offer?.problem {
            CareNotice(problem.words).accessibilityIdentifier("cannot-publish")
        } else if offer == nil {
            Text("Looking at the trails").foregroundStyle(.soft)
        }
    }

    private struct Standing: View {
        let title: String
        let text: String

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.heading).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("publishing-state")
                Text(text).foregroundStyle(.soft)
            }
        }
    }

    // MARK: On the page

    private func what(_ route: PublishedRoute) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupName("What others get").padding(.top, -14)
            SettingsList {
                FactLine("The name", nil, route.name)
                FactLine("The length", nil, Units.long(Double(route.length)))
                FactLine("The line", nil, "The blue one on the map.")
            }
            SmallPrint("Nothing else: not who made it, not when, and nothing about your hikes.")
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupName("Good to know")
            SettingsList {
                FactLine(
                    "A person looks at it first", nil,
                    "Nobody else gets it before that. We may not use it, and then you see why here.")
                FactLine(
                    "You can take it back", nil,
                    "At any time. It’s gone from other iPhones with their next look for new trails. Whoever has saved a copy keeps it."
                )
                FactLine(
                    "You sign in with Apple", nil,
                    "Only so that nobody else can take it back. We ask for neither your name nor your email address. You can delete your account under “Your data” in Settings."
                )
                FactLine(
                    "What our server sees", nil,
                    "The IP address of your connection, which we don’t keep. Cloudflare runs the server for us, and keeps a list of some requests for about a month."
                )
            }
        }
    }

    // MARK: Buttons

    private var publish: some View {
        Button("Publish") { if routes.isSignedIn { send() } else { asksToSignIn = true } }
            .buttonStyle(.main).disabled(offer == nil || offer?.problem != nil)
    }

    @ViewBuilder private var buttons: some View {
        switch state {
        case let state? where needsOther || isOfUnknown:
            Button(signInAsAuthor) { asksToSignIn = true }.buttonStyle(.main)
            if state != .takingBack { Button("Take it back") { takeBack() }.buttonStyle(.outline) }
        case .sending, .takingBack:
            if needsSignIn {
                Button("Sign in") { asksToSignIn = true }.buttonStyle(.main)
            } else {
                Button(routes.isBusy ? state == .sending ? "Sending" : "Taking it back" : "Try now") { routes.run() }
                    .buttonStyle(MainButton(isBusy: routes.isBusy)).disabled(routes.isBusy)
            }
            if state == .sending { Button("Don’t publish it") { takeBack() }.buttonStyle(.quiet) }
        default: Button("Take it back") { takeBack() }.buttonStyle(.outline)
        }
    }

    private var signInAsAuthor: String { routes.isSignedIn ? "Sign in with another account" : "Sign in" }

    private func signIn() {
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await routes.signIn()
                asksToSignIn = false
                // The page is open, so how it stands is asked too. That may be another account than before.
                if isOpen { send() } else { routes.run(.standing) }
            } catch {
                guard let words = PublishWords.problem(error) else { return }
                asksToSignIn = false
                model.problem = words
            }
        }
    }

    private func send() {
        guard let offer else { return }
        attempt { try routes.publish(offer, of: plan.id) }
    }

    private func takeBack() {
        guard let entry else { return }
        attempt { try routes.takeBack(entry.id) }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { model.problem = PublishWords.problem(error) }
    }
}

/// Before Apple asks.
struct SignInSheet: View {
    var title = "Sign in to publish"
    var texts = [
        "It shows our server that a route is yours, so that only you can take it back.",
        "We ask Apple for neither your name nor your email address, and we don’t keep your Apple Account. Nobody sees who published a route.",
    ]
    let isBusy: Bool
    let act: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AskSheet(title: title, texts: texts) {
            AppleButton(act: act).disabled(isBusy).opacity(isBusy ? 0.5 : 1)
            Button("Not now") { dismiss() }.buttonStyle(.quiet)
        }
    }
}

/// On the page of a route of the hiker's own.
struct PublishLine: View {
    let plan: RoutePlan
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hikers.isOffered {
            SettingsList {
                PageLine(
                    "Publish this route", model.hikers.entry(of: plan.id).map(model.hikers.short),
                    page: .publish(plan.id),
                    at: .half)
            }
            .padding(.top, 10).padding(.bottom, 14)
        }
    }
}
