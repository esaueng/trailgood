// Not on the watch: it shows no photos.
#if !os(watchOS)
    import Foundation
    import Synchronization

    /// Gets the photos of other hikers ahead of time, and sends what the hiker reports. Like `RoutePublisher` it only tries when it is asked
    /// to, and never during a hike.
    ///
    /// Nothing that it asks for depends on what the hiker looks at: it is the whole list, and then the pictures of whole regions in the
    /// order of that list.
    public actor PhotoGetter {
        /// What may be asked for right now.
        public enum Way: Sendable {
            /// No connection, or a hike.
            case none
            /// The list and reports, which are small.
            case anything
            /// Pictures too.
            case wifi
        }

        /// Which photos belong on this iPhone.
        public struct Wish: Sendable {
            /// Those whose maps are here.
            var regions: Set<Region.ID>
            /// Where a trail is. Nil for one that isn't in the trails on this iPhone.
            var region: @Sendable (Hike.ID) -> Region.ID?

            public init(regions: Set<Region.ID>, region: @escaping @Sendable (Hike.ID) -> Region.ID?) {
                (self.regions, self.region) = (regions, region)
            }
        }

        private let shelf: PhotoShelf
        private let box: any PhotoListBox
        /// Those that the service doesn't have, or has wrong. They aren't asked for again before there is another list.
        private var bad: Set<URL> = []
        /// What was begun last. It waits for the one before.
        private struct Step: Sendable {
            var stop: @Sendable () -> Void
            var end: @Sendable () async -> Void
        }
        private let last = Mutex<Step?>(nil)

        /// As many new pictures are shown at once.
        private static let some = 20
        /// After so many that don't come, one after the other, the others wouldn't come either.
        private static let patience = 3

        public init(shelf: PhotoShelf, box: any PhotoListBox) { (self.shelf, self.box) = (shelf, box) }

        /// One round after the other.
        ///
        /// - Parameters:
        ///   - wish: Nil when the hiker wants no photos. Then all are deleted, and only reports that wait are sent.
        ///   - way: Asked before each request.
        ///   - here: Gets the photos whose pictures are on this iPhone, and the bytes of all that is stored, each time these are others.
        /// - Returns: Why a report still waits. Nil otherwise.
        @discardableResult
        public func run(
            _ wish: Wish?, way: @escaping @Sendable () async -> Way,
            here: @escaping @Sendable ([ListedPhoto], Int) async -> Void
        ) async -> RouteBoxProblem? {
            let task = last.withLock { last in
                let before = last
                let task = Task {
                    await withTaskCancellationHandler {
                        await before?.end()
                    } onCancel: {
                        before?.stop()
                    }
                    return await self.round(wish, way, here)
                }
                last = Step(stop: { task.cancel() }, end: { _ = await task.value })
                return task
            }
            return await task.value
        }

        /// Stops at once, also in the middle of a request: a hike begins, or other photos are wanted.
        public nonisolated func stop() { last.withLock(\.self)?.stop() }

        private func round(
            _ wish: Wish?, _ way: @Sendable () async -> Way, _ here: @Sendable ([ListedPhoto], Int) async -> Void
        ) async -> RouteBoxProblem? {
            // What has to go goes first, and without a connection. Also when this round was stopped before it began.
            var wanted = await tidy(wish, here)
            let problem = await report(way)
            guard let wish, !wish.regions.isEmpty, problem != .noConnection else { return problem }
            if shelf.isOld(), await way() != .none, !Task.isCancelled {
                // Nobody waits for it, and the old one is still good.
                if let list = try? await box.list(), !Task.isCancelled, (try? shelf.take(list)) != nil {
                    bad = []
                    wanted = await tidy(wish, here)
                }
            }
            await fetch(wanted, way, here)
            return problem
        }

        /// - Returns: Those that belong here, in the order of the list.
        private func tidy(
            _ wish: Wish?, _ here: @Sendable ([ListedPhoto], Int) async -> Void
        ) async -> [ListedPhoto] {
            guard let wish else {
                shelf.empty()
                await here([], 0)
                return []
            }
            // Without knowing what the hiker has hidden, nothing is shown, and nothing deleted either.
            guard let wanted = try? shelf.wanted(in: wish.regions, region: wish.region) else {
                await here([], shelf.bytes())
                return []
            }
            shelf.keep(only: wanted)
            await here(shelf.here(wanted), shelf.bytes())
            return wanted
        }

        private func report(_ way: @Sendable () async -> Way) async -> RouteBoxProblem? {
            do {
                for report in try shelf.reports {
                    guard await way() != .none, !Task.isCancelled else { return nil }
                    do throws(RouteBoxProblem) { try await box.report(report.id, for: report.reason) } catch {
                        // Not one that the service will ever take.
                        if error != .refused { throw error }
                    }
                    try shelf.hasLeft(report)
                }
                return nil
            } catch { return Task.isCancelled ? nil : error as? RouteBoxProblem ?? .notNow }
        }

        private func fetch(
            _ wanted: [ListedPhoto], _ way: @Sendable () async -> Way,
            _ here: @Sendable ([ListedPhoto], Int) async -> Void
        ) async {
            let there = Set(shelf.here(wanted))
            var (new, failed) = (0, 0)
            for photo in wanted where !there.contains(photo) && !bad.contains(shelf.file(of: photo)) {
                guard failed < Self.patience, shelf.hasRoom(for: photo), await way() == .wifi, !Task.isCancelled else {
                    break
                }
                do {
                    let data = try await box.picture(of: photo)
                    // A hike has begun meanwhile.
                    if Task.isCancelled { break }
                    try shelf.put(data, as: photo)
                    (new, failed) = (new + 1, 0)
                } catch RouteBoxProblem.noConnection { break } catch {
                    if Task.isCancelled { break }
                    // A full disk says nothing about the picture.
                    if error as? RouteBoxProblem == .refused || (error as? CocoaError)?.code == .fileReadCorruptFile {
                        bad.insert(shelf.file(of: photo))
                    }
                    failed += 1
                    continue
                }
                if new.isMultiple(of: Self.some) { await here(shelf.here(wanted), shelf.bytes()) }
            }
            if new > 0 { await here(shelf.here(wanted), shelf.bytes()) }
        }
    }
#endif
