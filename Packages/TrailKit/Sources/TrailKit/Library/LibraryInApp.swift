import Foundation

extension SigningKey {
    /// The only keys the app trusts, in every build. A debug build can be told to trust another one, but only together
    /// with another place to get the files from.
    static let builtIn: [SigningKey] = [
        SigningKey(id: "app-1", base64: "pCXJISPteWHR2C21UO6kPI6c4T+IDZKquT/spApDmTI=")
    ].compactMap(\.self)

    /// The only keys that can sign a route of another hiker. They are for nothing else, and the ones above aren't for routes.
    /// share/README.md, "The key for the signatures", says where the private part is.
    static let forRoutes: [SigningKey] = [
        SigningKey(id: "routes-1", base64: "KUKGADd45pYIoIQyE1BL/WqHCa44QgjuhUWEH4Fb+9I=")
    ].compactMap(\.self)
}

// Not on the watch, as `WebSource` isn't there either.
#if !os(watchOS)
    /// Where iOS tells what it has downloaded while the app was closed.
    public struct LibraryEvents: Sendable {
        /// For `.backgroundTask(.urlSession(...))`.
        public static let session = "app.trailgood.maps"

        let library: Library
        let source: WebSource

        /// Waits until everything that has come is put away, or iOS ends the task.
        public func handle() async {
            await source.events()
            await library.settle()
            await library.settleWatchMap()
        }
    }

    extension Library {
        /// The library of the app. Create only one: iOS has one background session with this name.
        ///
        /// - Parameters:
        ///   - root: A folder that nothing else uses. It is left out of backups.
        ///   - bundle: The folder in the app with an edition, without the maps of the regions.
        ///   - rule: What holds now. See `cellularChanged`.
        public static func inApp(
            root: URL, bundle: URL?, rule: @escaping @Sendable () -> CellularRule = { CellularRule() }
        ) -> (library: Library, events: LibraryEvents) {
            inApp(root: root, bundle: bundle, keys: SigningKey.builtIn, base: WebSource.base, rule)
        }

        private static func inApp(
            root: URL, bundle: URL?, keys: [SigningKey], base: URL, _ rule: @escaping @Sendable () -> CellularRule
        ) -> (library: Library, events: LibraryEvents) {
            let store = LibraryStore(root: root, bundle: bundle, keys: keys)
            let maps = WebSource(.background(identifier: LibraryEvents.session), base: base, parts: store.parts)
            let library = Library(
                store: store, quick: WebSource(.foreground, base: base, parts: store.parts), slow: maps,
                rule: rule)
            return (library, LibraryEvents(library: library, source: maps))
        }

        #if DEBUG
            /// For tests of the app: an edition from a folder, or from a server on this computer, signed with a throwaway key.
            /// Not in the app that people get.
            ///
            /// - Parameter pause: Before each piece of a file from a folder, to have time to look at a download.
            public static func forTests(
                root: URL, bundle: URL?, from base: URL, key: SigningKey, pause: Duration = .zero,
                rule: @escaping @Sendable () -> CellularRule = { CellularRule() }
            ) -> Library {
                let store = LibraryStore(root: root, bundle: bundle, keys: [key])
                guard base.isFileURL else {
                    precondition(["localhost", "127.0.0.1"].contains(base.host()), "Only this computer")
                    let source = WebSource(.foreground, base: base, parts: store.parts)
                    return Library(store: store, quick: source, slow: source, rule: rule)
                }
                let source = FolderSource(folder: base, parts: store.parts, pause: pause)
                return Library(store: store, quick: source, slow: source, rule: rule)
            }

            /// The map of a region is on the iPhone from the start.
            ///
            /// - Parameter hasContours: Else it is one from before there were height lines.
            public func putMap(of id: Region.ID, from folder: URL, hasContours: Bool = true) async throws {
                guard let region = newest?.region(id) else { return }
                try await takeOver(
                    basemap: folder.appending(path: region.basemap.name),
                    terrain: folder.appending(path: region.terrain.name),
                    contours: hasContours ? region.contours.map { folder.appending(path: $0.name) } : nil, as: id)
            }
        #endif
    }

    #if DEBUG
        /// Gets the files from a folder. While that has a file with the name `offline` there is no connection, and with one
        /// named `cellular` no Wi-Fi: then a download waits, as iOS does.
        struct FolderSource: AssetSource {
            var folder: URL
            var parts: URL
            var index = AppIndex.name
            var pause = Duration.zero

            private func has(_ name: String) -> Bool {
                FileManager.default.fileExists(atPath: folder.appending(path: name).path)
            }

            func index() async throws -> Data {
                if has("offline") { throw URLError(.notConnectedToInternet) }
                guard let data = try? Data(contentsOf: folder.appending(path: index)) else {
                    throw LibraryProblem.missing(index)
                }
                return data
            }

            func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
                guard let file = try? FileHandle(forReadingFrom: folder.appending(path: piece.name)) else {
                    throw LibraryProblem.missing(piece.name)
                }
                defer { try? file.close() }
                let onCellular = piece.mayUseCellular()
                while has("offline") || !onCellular && has("cellular") {
                    try await Task.sleep(for: .milliseconds(100))
                }
                try file.seek(toOffset: UInt64(piece.range.lowerBound))
                try await Task.sleep(for: pause)
                let data = try file.read(upToCount: piece.range.count) ?? Data()
                try data.write(to: parts.appending(path: piece.key), options: .atomic)
                received(data.count)
            }

            func stop(except files: [String: Bool]) async {}
        }
    #endif
#endif
