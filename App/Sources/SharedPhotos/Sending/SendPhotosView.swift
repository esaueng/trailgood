import SwiftUI
import TrailKit

/// At the end of the photos of a finished hike. Nothing else ever asks.
struct SendPhotosLine: View {
    let recording: HikeRecording
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.sentPhotos.isOffered, recording.endedAt != nil, model.photos.of(recording.id)?.isEmpty == false {
            let count = model.sentPhotos.entries(of: recording.id).count { !$0.state.isOver }
            SettingsList {
                PageLine(
                    "Show photos to other hikers", count == 0 ? nil : "\(count) sent", page: .sendPhotos(recording))
            }
        }
    }
}

/// Picks from the photos of a hike those that other hikers may see, and says how the ones stand that were sent.
struct SendPhotosView: View {
    let recording: HikeRecording
    let edition: Edition
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var found: [HikePhoto.ID: Result<PhotosToSend.Chosen, PhotosToSend.Trouble>]?
    @State private var picked: Set<HikePhoto.ID> = []
    @ScaledMetric(relativeTo: .footnote) private var wide = 104.0

    private struct Occasion: Hashable {
        var version: HikeStore.Version?
        var photos: [HikePhoto.ID]
    }

    private var sent: PhotoSending { model.sentPhotos }

    var body: some View {
        let all = model.photos.of(recording.id) ?? []
        let open = all.filter { sent.entry(of: $0.id)?.state.isOver ?? true }
        let entries = sent.entries(of: recording.id)
        let chosen = open.filter { picked.contains($0.id) }.compactMap { try? found?[$0.id]?.get() }
        SheetPage(hasButtons: !open.isEmpty) {
            PageTitle(title: "Show photos to others", text: recording.hikeName)
            Text(
                open.isEmpty
                    ? "You have sent all photos of this hike."
                    : "They help others see what the trail is like. Pick some, and look at each before it goes."
            )
            .foregroundStyle(.ink).padding(.top, 10).padding(.bottom, 16)
        } content: {
            if !open.isEmpty {
                grid(open)
                ForEach(troubles(open), id: \.self) { SmallPrint(SentPhotoWords.why($0)) }
            }
            if !entries.isEmpty {
                GroupName("From this hike")
                SettingsList { ForEach(entries) { SentPhotoRow(entry: $0, edition: edition) } }
                SentPhotosNews(saysUnfinished: true)
            }
            if !open.isEmpty { rules }
        } buttons: {
            Button(chosen.isEmpty ? "Pick some photos" : "Look at \(SentPhotoWords.photos(chosen.count))") {
                guard let photos = sent.photosToSend(chosen, of: recording.id) else { return }
                picked = []
                model.frame.open(.checkPhotos(photos), at: .tall)
            }
            .buttonStyle(.main).disabled(chosen.isEmpty)
        }
        .onMap(MapScene())
        .task(id: Occasion(version: model.versions[recording.id], photos: all.map(\.id))) {
            let new = await PhotosToSend.find(all, of: recording, in: model.store, on: edition)
            if !Task.isCancelled { found = new }
        }
        .task { if entries.contains(where: { !$0.state.isOver }) { sent.run(asksHowTheyStand: true) } }
    }

    private func troubles(_ photos: [HikePhoto]) -> [PhotosToSend.Trouble] {
        var all: [PhotosToSend.Trouble] = []
        for photo in photos {
            if case .failure(let trouble) = found?[photo.id], !all.contains(trouble) { all.append(trouble) }
        }
        return all
    }

    private func grid(_ photos: [HikePhoto]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: min(wide, 150)), spacing: 10, alignment: .top)], alignment: .leading,
            spacing: 12
        ) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                PickPhoto(
                    file: model.photos.picture(of: photo.id, in: recording.id),
                    name: PhotoWords.number(index, of: photos.count), words: words(photo),
                    state: state(photo), isPicked: picked.contains(photo.id)
                ) { picked.formSymmetricDifference([photo.id]) }
            }
        }
    }

    private func state(_ photo: HikePhoto) -> PickPhoto.Possible {
        switch found?[photo.id] {
        case nil: .notYet
        case .success: .yes
        case .failure: .no
        }
    }

    private func words(_ photo: HikePhoto) -> String {
        if case .failure(let trouble) = found?[photo.id] { return SentPhotoWords.trouble(trouble) }
        return PhotoWords.short(photo.spot)
    }

    @ViewBuilder private var rules: some View {
        GroupName("What you can send")
        SettingsList {
            FactLine("Only your own photos", nil, "You took them yourself.")
            FactLine("No children", nil, "Also not small in the background, and not blurred.")
            FactLine("Nobody who can be recognized", nil, "And nobody at all who hasn’t agreed.")
            FactLine("Nothing private", nil, "No number plates, homes, papers or screens.")
            AwayLine("All rules for photos", "Opens on trailgood.app.", to: HikerPhotos.rules)
        }
    }
}

/// One to pick.
private struct PickPhoto: View {
    enum Possible { case notYet, yes, no }

    let file: URL
    let name: String
    let words: String
    let state: Possible
    let isPicked: Bool
    let pick: () -> Void
    @State private var picture: UIImage?

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 4) {
                Color.mist.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let picture {
                            Image(uiImage: picture).resizable().scaledToFill().allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 16))
                    .opacity(state == .no ? 0.4 : 1)
                    .overlay {
                        if isPicked { RoundedRectangle(cornerRadius: 16).strokeBorder(.lake, lineWidth: 4) }
                    }
                    .overlay(alignment: .topTrailing) { if state != .no { mark.padding(8) } }
                Text(words).font(.footnote).foregroundStyle(.ink).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(WordsButton()).disabled(state != .yes)
        .accessibilityLabel("\(name), \(Units.spoken(words))")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("pick-photo")
        .task { picture = await PhotoPictures.shared.small(file) }
    }

    private var mark: some View {
        ZStack {
            Circle().fill(isPicked ? Color.lake : .paper)
            Circle().strokeBorder(isPicked ? Color.lake : .soft, lineWidth: 2)
            if isPicked {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.onLake)
            }
        }
        .frame(width: 28, height: 28).accessibilityHidden(true)
    }
}
