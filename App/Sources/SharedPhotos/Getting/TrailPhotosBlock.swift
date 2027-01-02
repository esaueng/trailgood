import SwiftUI
import TrailKit

/// On the page of a trail: what other hikers saw there, in the order along it. Nothing at all when there is none.
struct TrailPhotosBlock: View {
    let trail: String
    let photos: [PlacedPhoto]
    /// Opens one large.
    let open: (ListedPhoto.ID) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if !photos.isEmpty {
            PageBlock(TrailPhotoWords.title) {
                ScrollView(.horizontal) {
                    // A lazy one, as there can be 200. All words are as high as those of the first.
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(photos) { placed in
                            if let file = model.trailPhotos.file(of: placed.photo) {
                                SmallPhoto(
                                    file: file, words: TrailPhotoWords.month(placed.photo.month, isShort: true)
                                ) { open(placed.id) }
                                // With the largest text the year is under the month.
                                .lineLimit(textSize.isAccessibilitySize ? 2 : 1, reservesSpace: true)
                                .accessibilityLabel(TrailPhotoWords.spoken(placed, on: trail))
                                .accessibilityIdentifier("trail-photo")
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .scrollIndicators(.hidden)
                // To the edges of the screen, so that it is seen to go on.
                .padding(.horizontal, -18)
                Text(TrailPhotoWords.then).font(.subheadline).foregroundStyle(.soft)
            }
        }
    }
}

extension View {
    /// Finds the photos on `hike`, and opens one that was tapped here or on the map.
    func trailPhotos(on hike: Hike, _ found: Binding<[PlacedPhoto]>, open: Binding<OpenTrailPhoto?>) -> some View {
        modifier(TrailPhotosOn(hike: hike, found: found, open: open))
    }
}

struct OpenTrailPhoto: Identifiable { let id: ListedPhoto.ID }

private struct TrailPhotosOn: ViewModifier {
    private struct Wish: Equatable {
        var hike: Hike.ID
        var isOutline: Bool
        var change: Int
    }

    let hike: Hike
    @Binding var found: [PlacedPhoto]
    @Binding var open: OpenTrailPhoto?
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen

    func body(content: Content) -> some View {
        content
            .task(id: Wish(hike: hike.id, isOutline: hike.isOutline, change: model.trailPhotos.change)) {
                guard model.trailPhotos.isOffered else { return }
                let new = await model.trailPhotos.placed(on: hike)
                if !Task.isCancelled, new != found { found = new }
            }
            .onChange(of: model.frame.map.tappedTrailPhoto) {
                guard isOpen, let tapped = model.frame.map.tappedTrailPhoto else { return }
                model.frame.map.tappedTrailPhoto = nil
                if found.contains(where: { $0.id == tapped }) { open = OpenTrailPhoto(id: tapped) }
            }
            .fullScreenCover(item: $open) { TrailPhotoViewer(trail: hike.name, photos: found, shown: $0.id) }
    }
}
