import Foundation

extension Library {
    /// The library of the watch app. It asks nobody for anything: newer editions come as parcels from the phone, and it
    /// checks them by the same keys.
    ///
    /// - Parameters:
    ///   - root: A folder that nothing else uses. It is left out of backups.
    ///   - bundle: The folder in the app with an edition, without any maps.
    public static func onWatch(root: URL, bundle: URL?, notes: StepNotes? = nil) -> Library {
        onWatch(root: root, bundle: bundle, notes, SigningKey.builtIn)
    }

    private static func onWatch(root: URL, bundle: URL?, _ notes: StepNotes?, _ keys: [SigningKey]) -> Library {
        var store = LibraryStore(root: root, bundle: bundle, keys: keys, isOnWatch: true)
        store.notes = notes
        return Library(store: store, quick: Nowhere(), slow: Nowhere())
    }

    #if DEBUG
        /// For tests of the watch app: an edition signed with a throwaway key. Not in the app that people get.
        public static func onWatch(root: URL, bundle: URL?, notes: StepNotes? = nil, key: SigningKey) -> Library {
            onWatch(root: root, bundle: bundle, notes, [key])
        }

        /// As if it came from an iPhone that has the edition in `folder`: all files of it in one. For tests of the watch app.
        /// - Returns: The number of the edition.
        public static func writeParcel(of folder: URL, key: SigningKey, to file: URL) throws -> Int {
            let index = try AppIndex(signed: Data(contentsOf: folder.appending(path: AppIndex.name)), keys: [key])
            let store = LibraryStore(root: file.appendingPathExtension("root"), bundle: folder, keys: [key])
            try EditionParcel.write(
                Edition(index, in: store), with: Set(index.trailFiles.map(\.sha256)), to: file)
            return index.edition
        }
    #endif
}

/// For a device that connects to nothing.
struct Nowhere: AssetSource {
    func index() async throws -> Data { throw LibraryProblem.missing(AppIndex.name) }
    func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
        throw LibraryProblem.missing(piece.name)
    }
    func stop(except files: [String: Bool]) async {}
}
