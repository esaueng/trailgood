import TrailKit
import UIKit

/// Small pictures of the photos, for the row and for the map. Those that were read stay as long as there is memory.
@MainActor
final class PhotoPictures {
    static let shared = PhotoPictures()

    /// Large enough for the row, pixels.
    private static let small = 420
    private let pictures = NSCache<NSURL, UIImage>()

    private init() { pictures.countLimit = 80 }

    /// When it was read before.
    func known(_ file: URL) -> UIImage? { pictures.object(forKey: file as NSURL) }

    /// Nil when the file is gone or can't be read.
    func small(_ file: URL) async -> UIImage? {
        if let known = known(file) { return known }
        guard let image = await Self.read(file, longest: Self.small) else { return nil }
        pictures.setObject(image, forKey: file as NSURL)
        return image
    }

    /// For the whole screen. Kept nowhere.
    func large(_ file: URL) async -> UIImage? { await Self.read(file, longest: PhotoCopy.longest) }

    @concurrent
    private static func read(_ file: URL, longest: Int) async -> UIImage? {
        if Task.isCancelled { return nil }
        return PhotoCopy.image(at: file, longest: longest).map { UIImage(cgImage: $0) }
    }
}
