import SwiftUI
import TrailKit

/// The photos of a hike, each as large as the screen, in the order of the walk. Swiping goes from one to the next.
struct PhotoViewer: View {
    let hike: HikeRecording.ID
    @State var shown: HikePhoto.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asksToRemove = false
    @State private var problem: String?

    var body: some View {
        let all = model.photos.of(hike) ?? []
        let index = all.firstIndex { $0.id == shown } ?? 0
        let spot = all.indices.contains(index) ? all[index].spot : nil
        VStack(spacing: 0) {
            HStack {
                Text("\(index + 1) of \(all.count)").font(.heading).foregroundStyle(.ink).monospacedDigit()
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark").accessibilityHidden(true)
                }
                .buttonStyle(CircleButton()).accessibilityLabel("Close")
            }
            .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 6)
            TabView(selection: $shown) {
                ForEach(Array(all.enumerated()), id: \.element.id) { place, photo in
                    LargePhoto(file: model.photos.picture(of: photo.id, in: hike), isNear: abs(place - index) <= 1)
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .accessibilityElement()
            .accessibilityLabel(PhotoWords.number(index, of: all.count))
            .accessibilityValue(Units.spoken(PhotoWords.short(spot)))
            .accessibilityAddTraits(.isImage)
            .accessibilityAdjustableAction { direction in
                let next = direction == .increment ? index + 1 : index - 1
                if all.indices.contains(next) { shown = all[next].id }
            }
            .accessibilityIdentifier("large-photo")
            VStack(spacing: 2) {
                Text(PhotoWords.long(spot)).font(spot == nil ? .body : .heading).foregroundStyle(.ink)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("photo-place")
                Button("Remove this photo") { asksToRemove = true }.buttonStyle(QuietButton(color: .stop))
                    // With the largest text the picture gets smaller, and not the words shorter.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 4)
        }
        .background(.paper)
        .sheet(isPresented: $asksToRemove) {
            AskSheet(
                title: "Remove this photo?",
                texts: ["TrailGood deletes its copy. Nothing changes in Photos."]
                    + [model.sentPhotos.textBeforeDeleting(model.sentPhotos.entry(of: shown).map { [$0] } ?? [])]
                    .compactMap(\.self)
            ) {
                Button("Remove") {
                    asksToRemove = false
                    remove(all, index)
                }
                .buttonStyle(OutlineButton(color: .stop))
                Button("Keep it") { asksToRemove = false }.buttonStyle(.main)
            }
        }
        .alert(
            "That didn’t work",
            isPresented: .init {
                problem != nil
            } set: {
                if !$0 { problem = nil }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
        // The hike can be deleted under it, and the last photo removed.
        .onChange(of: all.isEmpty) { if all.isEmpty { dismiss() } }
        // One can begin on the watch, and nothing may lie over its warnings.
        .onChange(of: model.session?.id) { if model.session != nil { dismiss() } }
    }

    /// The next one shows then, or the one before the last.
    private func remove(_ all: [HikePhoto], _ index: Int) {
        guard all.indices.contains(index) else { return }
        do {
            try model.sentPhotos.forget(photo: all[index].id)
            try model.photos.remove(all[index].id, of: hike)
            let left = model.photos.of(hike) ?? []
            if let next = left.indices.contains(index) ? left[index] : left.last { shown = next.id }
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Only those next to the one that shows are in memory.
struct LargePhoto: View {
    let file: URL
    let isNear: Bool
    @State private var picture: UIImage?
    @State private var isBroken = false

    var body: some View {
        ZStack {
            if let picture = picture ?? (isNear ? PhotoPictures.shared.known(file) : nil) {
                Image(uiImage: picture).resizable().scaledToFit()
            } else if isBroken {
                Text("This photo can’t be read.").foregroundStyle(.soft)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isNear) {
            guard isNear else { return picture = nil }
            let new = await PhotoPictures.shared.large(file)
            if !Task.isCancelled { (picture, isBroken) = (new, new == nil) }
        }
    }
}
