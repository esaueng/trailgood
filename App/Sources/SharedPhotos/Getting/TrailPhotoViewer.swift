import SwiftUI
import TrailKit

/// The photos of other hikers on a trail, each as large as the screen, in the order along it. Swiping goes from one to the next.
struct TrailPhotoViewer: View {
    let trail: String
    /// Those that are still there. One that is reported or hidden is gone at once.
    let photos: [PlacedPhoto]
    @State var shown: ListedPhoto.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asks: Ask?
    @State private var problem: String?
    /// Where it was, for when the one that shows goes.
    @State private var place = 0
    @State private var high: CGFloat = 0
    @State private var words: CGFloat = 0

    /// It stays about the photo that showed when it was asked. A newer list can take that away meanwhile, and then another one shows.
    private enum Ask: Identifiable {
        case why(ListedPhoto.ID)
        case hide(ListedPhoto.ID)
        var id: String {
            switch self {
            case .why(let photo): "why \(photo)"
            case .hide(let photo): "hide \(photo)"
            }
        }
    }

    var body: some View {
        let index = photos.firstIndex { $0.id == shown }
        let now = index.map { photos[$0] }
        VStack(spacing: 0) {
            header(index)
            pages(index, now)
            if let now {
                ScrollView {
                    about(now).onGeometryChange(for: CGFloat.self, of: \.size.height) { words = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                // With the largest text the picture still has half of the screen.
                .frame(height: min(words, high / 2))
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { high = $0 }
        .background(.paper)
        .sheet(item: $asks) { ask in
            switch ask {
            case .why(let photo):
                PhotoReportSheet { reason in
                    asks = nil
                    act { try model.trailPhotos.report(photo, for: reason) }
                }
            case .hide(let photo):
                AskSheet(
                    title: "Hide this photo?",
                    texts: ["It goes from this iPhone at once, and never comes back. TrailGood tells nobody."]
                ) {
                    Button("Hide") {
                        asks = nil
                        act { try model.trailPhotos.hide(photo) }
                    }
                    .buttonStyle(OutlineButton(color: .stop))
                    Button("Keep it") { asks = nil }.buttonStyle(.main)
                }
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
        .onChange(of: index, initial: true) { if let index { place = index } }
        // The next one shows then, or the one before the last. A newer list can come without it too.
        .onChange(of: photos) {
            guard !photos.contains(where: { $0.id == shown }) else { return }
            if photos.isEmpty { dismiss() } else { shown = photos[min(place, photos.count - 1)].id }
        }
        // One can begin on the watch, and nothing may lie over its warnings.
        .onChange(of: model.session?.id) { if model.session != nil { dismiss() } }
    }

    private func header(_ index: Int?) -> some View {
        HStack {
            Text("\((index ?? 0) + 1) of \(photos.count)").font(.heading).foregroundStyle(.ink).monospacedDigit()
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
    }

    private func pages(_ index: Int?, _ now: PlacedPhoto?) -> some View {
        TabView(selection: $shown) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { place, placed in
                if let file = model.trailPhotos.file(of: placed.photo) {
                    LargePhoto(file: file, isNear: abs(place - (index ?? place)) <= 1).tag(placed.id)
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .accessibilityElement()
        .accessibilityLabel(now.map { TrailPhotoWords.spoken($0, on: trail) } ?? "")
        .accessibilityValue("\((index ?? 0) + 1) of \(photos.count)")
        .accessibilityAddTraits(.isImage)
        .accessibilityAdjustableAction { direction in
            guard let index else { return }
            let next = direction == .increment ? index + 1 : index - 1
            if photos.indices.contains(next) { shown = photos[next].id }
        }
        .accessibilityIdentifier("large-trail-photo")
    }

    private func about(_ photo: PlacedPhoto) -> some View {
        VStack(spacing: 4) {
            Text(TrailPhotoWords.month(photo.photo.month)).font(.heading).foregroundStyle(.ink)
                .accessibilityIdentifier("trail-photo-month")
            Text(
                ["From a hiker", TrailPhotoWords.place(photo)?.lowercasedFirst].compactMap(\.self).joined(
                    separator: ", ")
            )
            .foregroundStyle(.ink)
            Text(TrailPhotoWords.thenOne).font(.subheadline).foregroundStyle(.soft)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .buttonStyle(ChipButton()).padding(.top, 8)
            Link(destination: URL(string: "\(HikerPhotos.rules)#take-down")!) {
                Text("Are you in this photo? Ask us to remove it \(Image(systemName: "arrow.up.right"))")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.lake).frame(minHeight: 44)
            }
            .accessibilityLabel("Are you in this photo? Ask us to remove it. Opens trailgood.app")
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 4)
    }

    @ViewBuilder private var buttons: some View {
        Button("Report this photo") { asks = .why(shown) }
        Button("Hide this photo") { asks = .hide(shown) }
    }

    private func act(_ act: () throws -> Void) {
        do { try act() } catch { problem = error.localizedDescription }
    }
}

/// Asks what is wrong with it.
private struct PhotoReportSheet: View {
    let report: (PhotoReport) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AskSheet(
            title: "Report this photo?",
            texts: [
                "It goes from this iPhone at once, and never comes back. A person at TrailGood looks at your report. It doesn’t say who you are."
            ]
        ) {
            // In a list, so that all of them fit on the screen.
            SettingsList {
                ForEach(PhotoReport.allCases, id: \.self) { reason in
                    ActionLine(reason.words) { report(reason) }
                }
            }
            Button("Don’t report it") { dismiss() }.buttonStyle(.quiet)
        }
    }
}

extension String {
    /// After a comma.
    fileprivate var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
