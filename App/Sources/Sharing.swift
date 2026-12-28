import SwiftUI
import TrailKit
import UniformTypeIdentifiers

/// Makes a trail or a route a favorite, or takes its star away. Only the hiker sees it.
struct StarButton: View {
    let favorite: Favorite
    @Environment(AppModel.self) private var model

    var body: some View {
        let hasStar = model.favorites.contains(favorite)
        Button {
            model.star(favorite, !hasStar)
        } label: {
            Image(systemName: hasStar ? "star.fill" : "star").font(.system(size: 20, weight: .semibold))
                .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
        }
        .buttonStyle(CircleButton(hasGround: false))
        .accessibilityLabel("Favorite")
        .accessibilityAddTraits(hasStar ? .isSelected : [])
    }
}

/// The sign to share something, next to the name of its page.
struct ShareSign: View {
    var body: some View {
        Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .semibold)).accessibilityHidden(true)
    }
}

/// Sends a trail, as a link: AirDrop, Messages or whatever else is on the phone.
struct ShareTrail: View {
    let hike: Hike

    var body: some View {
        ShareLink(
            item: TrailLink.url(hike.id), subject: Text(hike.name), message: Text("\(hike.name), \(hike.place)")
        ) { ShareSign() }
        .buttonStyle(CircleButton(hasGround: false)).accessibilityLabel("Share")
    }
}

/// Sends a route, as a file. One that was drawn goes at once, as nothing in it is about the hiker.
struct ShareRoute: View {
    let plan: RoutePlan
    @State private var asks = false

    var body: some View {
        Group {
            if showsWhereSomeoneWalked {
                Button {
                    asks = true
                } label: {
                    ShareSign()
                }
            } else {
                ShareLink(item: file, preview: file.preview) { ShareSign() }
            }
        }
        .buttonStyle(CircleButton(hasGround: false)).accessibilityLabel("Share")
        .sheet(isPresented: $asks) {
            AskSheet(
                title: "Share this route",
                texts: [
                    plan.route.walkedOn == nil
                        ? "A part of its line isn’t on a trail. If someone walked it from their home, whoever gets the file can see where that is."
                        : "Its line is where you walked. If that begins at your home, whoever gets the file can see where it is.",
                    "The file has only the route’s name and its line. It doesn’t say who you are or when you were there.",
                ]
            ) {
                ShareLink(item: file, preview: file.preview) { Text("Share the file") }.buttonStyle(.main)
                Button("Not now") { asks = false }.buttonStyle(.quiet)
            }
        }
    }

    /// Made of a hike, or from a file that leads off the trails.
    private var showsWhereSomeoneWalked: Bool { plan.route.walkedOn != nil || !plan.own.isEmpty }

    private var file: SharedFile {
        SharedFile(name: plan.route.name) { [route = plan.route] in RouteFile.string(route) }
    }
}

/// Sends a hike, as a file. It always shows where the hiker walked, so the app says so first. When that was is a button of its
/// own: a switch would still be on for the next one who gets the file.
struct ShareHike: View {
    let recording: HikeRecording
    let store: HikeStore
    @State private var asks = false

    var body: some View {
        Button {
            asks = true
        } label: {
            ShareSign()
        }
        .buttonStyle(CircleButton(hasGround: false)).accessibilityLabel("Share")
        .sheet(isPresented: $asks) {
            AskSheet(
                title: "Share this hike",
                texts: [
                    "You send a file with where you walked. If that begins at your home, whoever gets it can see where it is.",
                    "It doesn’t say who you are. With the times it also says when you were where, and how fast.",
                ]
            ) {
                share("Share the file", hasTimes: false).buttonStyle(.main)
                share("Share it with the times", hasTimes: true).buttonStyle(.outline)
                Button("Not now") { asks = false }.buttonStyle(.quiet)
            }
        }
    }

    private func share(_ title: String, hasTimes: Bool) -> some View {
        let file = SharedFile(name: recording.hikeName) { [recording, store] in
            HikeGPX.string(name: recording.hikeName, fixes: try store.track(of: recording), hasTimes: hasTimes)
        }
        return ShareLink(item: file, preview: file.preview) { Text(title) }
    }
}

/// A GPX file, written when it is shared.
struct SharedFile: Transferable {
    /// Emptied when the app starts: what was shared last time has been read by then.
    static let folder = URL.temporaryDirectory.appending(path: "Shared", directoryHint: .isDirectory)
    let name: String
    let text: @Sendable () throws -> String

    var preview: SharePreview<Never, Never> { SharePreview("\(name).gpx") }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .gpx) { file in
            // A folder of its own, so that two of the same name don't meet.
            let folder = Self.folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = file.name.replacing("/", with: "-").replacing(":", with: "-")
            let url = folder.appending(path: "\(name).gpx")
            try Data(file.text().utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

extension UTType {
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}
