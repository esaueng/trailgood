import CoreTransferable
import PhotosUI
import SwiftUI

/// A photo that was picked in the system's picker. The app gets only those, and never sees the others.
struct PickedPhoto: PhotoSource {
    let item: PhotosPickerItem

    func file() async throws -> URL {
        guard let original = try await item.loadTransferable(type: Original.self) else {
            throw CocoaError(.fileReadUnknown)
        }
        return original.url
    }

    /// As a file, so that none has to fit into memory as a whole.
    private struct Original: Transferable {
        let url: URL

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { received in
                // iOS takes its own away right after this.
                let url = try HikePhotos.newFile(received.file.pathExtension)
                try FileManager.default.copyItem(at: received.file, to: url)
                return Original(url: url)
            }
        }
    }
}
