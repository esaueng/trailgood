import SwiftUI
import TrailKit

/// Under "Your data": all that the hiker has published, and the account for it.
struct PublishedView: View {
    @Environment(AppModel.self) private var model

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
            AccountBlock { routes.run(.standing) }
        }
        .onMap(MapScene())
        .task { if routes.isSignedIn { routes.run(.standing) } }
    }

    @ViewBuilder private func row(_ entry: OfferedRoutes.Entry) -> some View {
        let name = entry.name.isEmpty ? "A route without its name" : entry.name
        if let route = entry.route, model.routes.contains(where: { $0.id == route }) {
            PageLine(name, routes.short(entry), page: .publish(route), at: .half)
        } else if routes.isLeaving {
            FactLine(name, routes.short(entry))
        } else if entry.state == .takingBack {
            FactLine(
                name, entry.state.short,
                routes.isOfAnother(entry)
                    ? PublishWords.ofAnother(entry.state) : "It may still be there until this has worked.")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                FactLine(
                    name, routes.short(entry),
                    routes.isOfAnother(entry)
                        ? PublishWords.ofAnother(entry.state)
                        : entry.state.why ?? "The route isn’t on this iPhone any more.")
                Button("Take it back") {
                    do { try routes.takeBack(entry.id) } catch { model.problem = PublishWords.problem(error) }
                }
                .buttonStyle(ChipButton()).padding(.horizontal, 16).padding(.bottom, 12)
                .accessibilityLabel("Take \(name) back")
            }
        }
    }
}
