import Foundation

extension Library {
    /// The library of the watch app. It asks nobody for anything: newer editions come as parcels from the phone, and it
    /// checks them by the same keys.
    ///
    /// - Parameters:
    ///   - root: A folder that nothing else uses. It is left out of backups.
    ///   - bundle: The folder in the app with an edition, without any maps.
    public static func onWatch(root: URL, bundle: URL?) -> Library {
        onWatch(root: root, bundle: bundle, SigningKey.builtIn)
    }

    private static func onWatch(root: URL, bundle: URL?, _ keys: [SigningKey]) -> Library {
        Library(
            store: LibraryStore(root: root, bundle: bundle, keys: keys, isOnWatch: true), quick: Nowhere(),
            slow: Nowhere())
    }

    #if DEBUG
        /// For tests of the watch app: an edition signed with a throwaway key. Not in the app that people get.
        public static func onWatch(root: URL, bundle: URL?, key: SigningKey) -> Library {
            onWatch(root: root, bundle: bundle, [key])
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
