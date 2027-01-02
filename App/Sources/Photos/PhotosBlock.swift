import PhotosUI
import SwiftUI
import TrailKit

/// The hiker's own photos on the page of a finished hike: a row in the order of the walk, and the line that adds some.
struct PhotosBlock: View {
    let recording: HikeRecording
    /// Opens one large.
    let open: (HikePhoto.ID) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let all = model.photos.of(recording.id) ?? []
        let outcome = model.photos.outcomes[recording.id]
        Group {
            if all.isEmpty {
                VStack(alignment: .leading, spacing: 10) { rest(all, outcome) }.padding(.bottom, 14)
            } else {
                PageBlock(title: "Photos") {
                    EmptyView()
                } content: {
                    row(all)
                    if let text = PhotoWords.withoutPlace(all) {
                        Text(text).font(.subheadline).foregroundStyle(.soft)
                    }
                    rest(all, outcome)
                }
            }
        }
        .onDisappear { model.photos.forgetOutcome(of: recording.id) }
    }

    @ViewBuilder private func rest(_ all: [HikePhoto], _ outcome: HikePhotos.Outcome?) -> some View {
        if let outcome {
            ForEach(PhotoWords.problems(outcome), id: \.self) { CareNotice($0).padding(.top, -10) }
            if let text = PhotoWords.wereThere(outcome) {
                Text(text).font(.subheadline).foregroundStyle(.soft)
            }
        }
        AddPhotos(recording: recording, isFirst: all.isEmpty)
        SendPhotosLine(recording: recording)
    }

    private func row(_ all: [HikePhoto]) -> some View {
        ScrollView(.horizontal) {
            // Not a lazy one: that is only as high as its first ones, and cuts longer words of the others.
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(all.enumerated()), id: \.element.id) { index, photo in
                    SmallPhoto(
                        file: model.photos.picture(of: photo.id, in: recording.id),
                        words: PhotoWords.short(photo.spot)
                    ) { open(photo.id) }
                    .accessibilityLabel(
                        "\(PhotoWords.number(index, of: all.count)), \(Units.spoken(PhotoWords.short(photo.spot)))"
                    )
                }
            }
            .padding(.horizontal, 18)
        }
        .scrollIndicators(.hidden)
        // To the edges of the screen, so that it is seen to go on.
        .padding(.horizontal, -18)
    }
}

/// One of the row, with where on the hike it was.
private struct SmallPhoto: View {
    let file: URL
    let words: String
    let open: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var wide = 92.0
    @State private var picture: UIImage?
    @State private var isSeen = false

    var body: some View {
        let size = min(wide, 150)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Color.mist.frame(width: size, height: size)
                    .overlay {
                        if let picture {
                            // What is cut off of it must not take the taps of what is next to it.
                            Image(uiImage: picture).resizable().scaledToFill().allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 16))
                    .onScrollVisibilityChange(threshold: 0.01) { isSeen = $0 }
                    .task(id: isSeen) {
                        // Those out of sight take no memory of their own.
                        picture = isSeen ? await PhotoPictures.shared.small(file) : nil
                    }
                Text(words).font(.footnote).foregroundStyle(.ink).multilineTextAlignment(.leading)
                    .frame(width: size, alignment: .leading)
            }
        }
        .buttonStyle(WordsButton()).accessibilityHint("Opens it large")
    }
}

/// Opens the system's picker, or says how far the photos on their way are.
private struct AddPhotos: View {
    let recording: HikeRecording
    let isFirst: Bool
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        if let adding = model.photos.adding, adding.hike == recording.id {
            HStack(spacing: 14) {
                ProgressView().frame(width: 28).accessibilityHidden(true)
                Text(PhotoWords.adding(adding)).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline))
                    .foregroundStyle(.ink).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("adding-photos")
                Button("Stop") { model.photos.stop() }.buttonStyle(ChipButton())
            }
            .onGround()
        } else {
            picker
                .buttonStyle(WordsButton())
                // Until they are read nobody knows whether there are any. Two hikes at once would take twice the memory.
                .disabled(model.photos.of(recording.id) == nil || model.photos.adding != nil)
                .accessibilityIdentifier("add-photos")
        }
    }

    @ViewBuilder private var picker: some View {
        #if DEBUG
            if let test = TestLibrary.photos {
                Button {
                    model.photos.add(test, to: recording)
                } label: {
                    face
                }
            } else {
                systemPicker
            }
        #else
            systemPicker
        #endif
    }

    /// Without a photo library in it, as that would need a permission.
    private var systemPicker: some View {
        PhotosPicker(
            selection: $picked, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current
        ) { face }
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            model.photos.add(picked.map(PickedPhoto.init), to: recording)
            picked = []
        }
    }

    private var face: some View {
        HStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle").font(.system(size: 20, weight: .semibold)).foregroundStyle(.lake)
                .frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isFirst ? "Add photos" : "Add more photos")
                    .font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).foregroundStyle(.ink)
                Text(PhotoWords.staysHere(unlessSent: model.sentPhotos.isOffered)).font(.subheadline).foregroundStyle(
                    .soft)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").fontWeight(.bold).foregroundStyle(.lake).accessibilityHidden(true)
        }
        .onGround()
    }
}

extension View {
    /// As "Save as a route" has it.
    fileprivate func onGround() -> some View {
        padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 56)
            .background(.mist, in: .rect(cornerRadius: 18))
    }
}
