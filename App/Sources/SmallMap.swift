import MapLibre
import SwiftUI
import TrailKit

/// A hike as a small picture of its own map: the walk in green, or where the hiker walked in blue.
struct SmallMap: View {
    let subject: SmallMaps.Subject
    let edition: Edition

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        // Tells the size in the same pass, so that a picture there is already is on the first frame.
        GeometryReader { space in
            Picture(
                request: SmallMaps.Request(
                    subject: subject, ground: model.maps.ground(for: subject.regions, in: edition),
                    edition: edition.number, size: space.size, scale: scale, dark: colorScheme == .dark))
        }
        .accessibilityHidden(true)
    }

    private struct Picture: View {
        let request: SmallMaps.Request
        @State private var drawn: (key: String, image: UIImage)?

        var body: some View {
            let image = drawn.flatMap { $0.key == request.key ? $0.image : nil } ?? SmallMaps.shared.kept(request)
            Color(uiColor: MapLook.land)
                .overlay { if let image { Image(uiImage: image) } }
                .clipped()
                .task(id: request.key) {
                    // Held here too, as those that are kept can be dropped when memory is short.
                    if let image = await SmallMaps.shared.image(request) { drawn = (request.key, image) }
                }
        }
    }
}

/// Draws the small maps one after the other, first those on screen, and keeps them.
///
/// Those of the state's hikes are the same for everyone, so the last few hundred are also kept as files, for the next time
/// the app opens.
/// Those of the hiker's own hikes and routes show where they were or want to go. They are never written anywhere.
@MainActor
final class SmallMaps {
    enum Subject {
        case hike(Hike)
        case route(RoutePlan)
        /// Where the hiker walked, on the trails of a hike when the data still has it. `read` reads the recording.
        case walked(HikeRecording.ID, on: Hike?, read: @MainActor () async -> [[Coordinate]])
        /// These places on these trails, which the screen draws itself. `SmallMaps.point` says where they are.
        case places([Coordinate], on: [Hike])

        var regions: Set<Region.ID> {
            switch self {
            case .hike(let hike): Set([hike.region].compactMap(\.self))
            case .route(let plan): plan.regions
            case .walked(_, let hike, _): Set([hike?.region].compactMap(\.self))
            case .places(_, let hikes): Set(hikes.compactMap(\.region))
            }
        }
    }

    struct Request {
        let subject: Subject
        let ground: Ground
        let size: CGSize
        let scale: Double
        let dark: Bool
        /// Two with the same key look the same.
        let key: String

        @MainActor
        init(subject: Subject, ground: Ground, edition: Int, size: CGSize, scale: Double, dark: Bool) {
            (self.subject, self.ground, self.size, self.scale, self.dark) = (subject, ground, size, scale, dark)
            let look = "\(Int(size.width))x\(Int(size.height))@\(Int(scale))-\(dark ? "dark" : "light")"
            key =
                switch subject {
                case .hike(let hike): "\(SmallMaps.shared.digest(of: hike, on: ground, edition: edition))-\(look)"
                case .route(let plan):
                    "route \(plan.id) \(plan.route.line.hashValue) \(edition) \(ground.name) \(look)"
                case .walked(let id, _, _): "\(SmallMaps.walked(id)) \(edition) \(ground.name) \(look)"
                case .places(let places, let hikes):
                    "places \(places.hashValue) \(hikes.map(\.id)) \(edition) \(ground.name) \(look)"
                }
        }

        /// Only of a hike of the state.
        fileprivate var file: URL? {
            guard case .hike = subject else { return nil }
            return SmallMaps.folder.appending(path: "\(key).png")
        }
    }

    /// One that waits to be drawn.
    private final class Job {
        let request: Request
        var waiting: [UUID: CheckedContinuation<UIImage?, Never>] = [:]
        /// Drawn before anyone sees its row.
        var isAhead = false

        init(_ request: Request) { self.request = request }
    }

    static let shared = SmallMaps()
    /// In the lists, points.
    static let row = CGSize(width: 76, height: 76)
    /// Bytes: about 380 rows. A screen of Hikes has about 5 MB.
    private static let most = 64_000_000

    private var images: [String: (image: UIImage, bytes: Int, used: Int)] = [:]
    private var bytes = 0
    /// What the keys of deleted hikes begin with: one can still be being drawn.
    private var gone: Set<String> = []
    private var uses = 0
    private var jobs: [Job] = []
    private var drawing: Job?
    /// How often the app went to the background, where nothing can be drawn.
    private var timesLeft = 0

    private init() {
        Self.skipCredits()
        // Those on screen are held by their rows.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { SmallMaps.shared.forgetAll() } }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { SmallMaps.shared.timesLeft += 1 } }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { SmallMaps.shared.drawNext() } }
    }

    // MARK: Keeping them

    func kept(_ request: Request) -> UIImage? {
        guard let image = images[request.key]?.image else { return nil }
        uses += 1
        images[request.key]?.used = uses
        use(request.file)
        return image
    }

    private func keep(_ image: UIImage, for key: String) {
        guard images[key] == nil, !gone.contains(where: key.hasPrefix) else { return }
        uses += 1
        let size = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        images[key] = (image, size, uses)
        bytes += size
        while bytes > Self.most, let oldest = images.min(by: { $0.value.used < $1.value.used })?.key { drop(oldest) }
    }

    private func drop(_ key: String) { bytes -= images.removeValue(forKey: key)?.bytes ?? 0 }

    private func forgetAll() { (images, bytes) = ([:], 0) }

    private nonisolated static func walked(_ id: HikeRecording.ID) -> String { "walked \(id.uuidString)" }

    /// Of a hike that is deleted nothing stays.
    func forget(_ id: HikeRecording.ID) {
        gone.insert(Self.walked(id))
        renew(id)
    }

    /// The hike has another line now.
    func renew(_ id: HikeRecording.ID) {
        for key in images.keys where key.hasPrefix(Self.walked(id)) { drop(key) }
    }

    // MARK: Files

    private nonisolated static let root = URL.cachesDirectory.appending(path: "SmallMaps", directoryHint: .isDirectory)

    /// Another build of the app can draw differently.
    private nonisolated static let folder = {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return root.appending(path: "\(build)-2", directoryHint: .isDirectory)
    }()

    /// As many as this stay, about 5 MB, and this many are there before the first list is.
    private nonisolated static let (mostFiles, mostAtOnce) = (400, 40)

    /// Reads those used last before the first list is on screen, and removes those not used for long.
    func open(scale: Double) async {
        for (key, image) in await Self.readLast(scale: scale) { keep(image, for: key) }
    }

    @concurrent
    private static func readLast(scale: Double) async -> [(String, UIImage)] {
        let files = FileManager.default
        for old in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != folder.lastPathComponent { try? files.removeItem(at: old) }
        let used =
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? [])
            .map { file in
                (
                    file: file,
                    at: (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        ?? .distantPast
                )
            }.sorted { $0.at > $1.at }
        for old in used.dropFirst(mostFiles) { try? files.removeItem(at: old.file) }
        return used.prefix(mostAtOnce).compactMap { used in
            image(in: used.file, scale: scale).map { (used.file.deletingPathExtension().lastPathComponent, $0) }
        }
    }

    /// Which files were used since the app has opened.
    private var usedFiles: Set<String> = []

    /// Notes that this one was used now, so that others go first.
    private func use(_ file: URL?) {
        guard let file, usedFiles.insert(file.lastPathComponent).inserted else { return }
        Task(priority: .utility) { @concurrent in
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
        }
    }

    // MARK: Which picture it is

    private var digests: [Hike.ID: (edition: Int, ground: String, digest: String)] = [:]

    /// The same as long as the picture is, also the next time the app opens. So a newer edition, which comes twice a day,
    /// only draws the few again that have changed.
    private func digest(of hike: Hike, on ground: Ground, edition: Int) -> String {
        let ground = ground.name
        if let known = digests[hike.id], known.edition == edition, known.ground == ground { return known.digest }
        // FNV-1a. Swift's own hash is another one each time the app runs.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ value: UInt64) { hash = (hash ^ value) &* 0x100_0000_01b3 }
        func add(_ text: String) { for byte in text.utf8 { add(UInt64(byte)) } }
        func add(_ lines: [[Coordinate]]) {
            for line in lines {
                add(UInt64(line.count))
                for point in line {
                    add(UInt64(bitPattern: Int64(point.latitude * 1e5)))
                    add(UInt64(bitPattern: Int64(point.longitude * 1e5)))
                }
            }
        }
        add(hike.id)
        add(ground)
        add(hike.access.status.rawValue)
        add(hike.hasUnplacedClosure ? 1 : 0)
        add(hike.mayBePrivate == nil ? 0 : 1)
        add(hike.lines)
        for section in hike.sections {
            add(section.kind.rawValue)
            add(section.lines)
        }
        let digest = String(hash, radix: 16)
        digests[hike.id] = (edition, ground, digest)
        return digest
    }

    /// Ready to be shown, so that the main thread doesn't have to unpack it.
    private nonisolated static func image(in file: URL, scale: Double) -> UIImage? {
        (try? Data(contentsOf: file)).flatMap { UIImage(data: $0, scale: scale) }?.preparingForDisplay()
    }

    @concurrent
    private static func read(_ file: URL, scale: Double) async -> UIImage? { image(in: file, scale: scale) }

    private nonisolated static func write(_ image: UIImage, to file: URL) {
        Task(priority: .utility) { @concurrent in
            // Without it the map is only drawn again.
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? image.pngData()?.write(to: file, options: .atomic)
        }
    }

    // MARK: Drawing them

    func image(_ request: Request) async -> UIImage? {
        if let image = kept(request) { return image }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                guard !Task.isCancelled else { return done.resume(returning: nil) }
                job(for: request).waiting[id] = done
                drawNext()
            }
        } onCancel: {
            // Scrolled away while it waited.
            Task { @MainActor in self.leave(id) }
        }
    }

    /// Draws the rows that come next in a list when nothing on screen waits for its map, and no longer those that were next
    /// before.
    func drawAhead(_ requests: [Request]) {
        for job in jobs { job.isAhead = false }
        for request in requests where images[request.key] == nil { job(for: request).isAhead = true }
        dropUnwanted()
        drawNext()
    }

    private func job(for request: Request) -> Job {
        if let job = jobs.first(where: { $0.request.key == request.key }) { return job }
        let job = Job(request)
        jobs.append(job)
        return job
    }

    private func leave(_ id: UUID) {
        for job in jobs { job.waiting.removeValue(forKey: id)?.resume(returning: nil) }
        dropUnwanted()
    }

    /// The one being drawn is kept when it's done, so whoever comes back meanwhile waits for that.
    private func dropUnwanted() { jobs.removeAll { $0.waiting.isEmpty && !$0.isAhead && $0 !== drawing } }

    /// Only with the app open: iOS stops one that draws maps in the background, as after a restart during a hike.
    private func drawNext() {
        guard Self.isInFront, drawing == nil, let job = jobs.first(where: { !$0.waiting.isEmpty }) ?? jobs.first
        else { return }
        drawing = job
        Task {
            do {
                let image = try await make(job.request)
                if let image { keep(image, for: job.request.key) }
                jobs.removeAll { $0 === job }
                for done in job.waiting.values { done.resume(returning: image) }
                drawing = nil
            } catch {
                // It stays in the queue until the app is back.
                drawing = nil
                dropUnwanted()
            }
            drawNext()
        }
    }

    private static var isInFront: Bool { UIApplication.shared.applicationState != .background }

    /// The app went to the background before the map was done.
    private struct Left: Error {}

    private func make(_ request: Request) async throws(Left) -> UIImage? {
        if let image = kept(request) { return image }
        guard let file = request.file else { return try await draw(request) }
        if let image = await Self.read(file, scale: request.scale) { return image }
        let image = try await draw(request)
        if let image { Self.write(image, to: file) }
        return image
    }

    private func draw(_ request: Request) async throws(Left) -> UIImage? {
        let size = request.size
        let short = min(size.width, size.height)
        guard short >= 1 else { return nil }
        let detail: MapStyle.Detail = short < 90 ? .tiny : .small
        let before = timesLeft
        let sketch = await Self.sketch(request)
        // The phone can have been locked while the recording or the file was read, and a locked one doesn't give all.
        guard Self.isInFront, timesLeft == before else { throw Left() }
        guard let bounds = sketch.bounds, let url = MapStyle.url(of: request.ground, dark: request.dark, detail: detail)
        else { return nil }

        let options = MLNMapSnapshotOptions(styleURL: url, camera: MLNMapCamera(), size: size)
        options.camera = MLNMapCamera(
            lookingAtCenter: Self.middle(of: bounds), acrossDistance: 1000, pitch: 0, heading: 0)
        options.zoomLevel = Self.zoom(bounds, in: size, margin: Self.margin(in: size))
        options.scale = request.scale
        options.showsLogo = false
        options.showsAttribution = false
        let snapshotter = MLNMapSnapshotter(options: options)
        let image: UIImage? = await withCheckedContinuation { done in
            // The lines are drawn on a queue of MapLibre, and not on the main thread.
            snapshotter.start(overlayHandler: sketch.drawing) { snapshot, _ in done.resume(returning: snapshot?.image) }
        }
        // One that was being drawn then can be empty.
        guard timesLeft == before else { throw Left() }
        return image
    }

    private static func sketch(_ request: Request) async -> Sketch {
        let short = min(request.size.width, request.size.height)
        var sketch = Sketch(
            size: request.size, scale: request.scale, dark: request.dark,
            thin: short < 90 ? 0.6 : short < 200 ? 0.8 : 1)
        func draw(_ drawn: Hike.Drawn) {
            sketch.lines = [
                (drawn.other, .other), (drawn.otherDots, .otherDots), (drawn.unknown, .unknown), (drawn.walk, .walk),
                (drawn.walkDots, .walkDots), (drawn.closed, .closed),
            ]
        }
        func show(_ hike: Hike) {
            sketch.shown = hike.lines
            sketch.isClosed = hike.access.status == .closed
            if sketch.isClosed { sketch.lines = [(hike.lines, .other)] } else { draw(hike.drawn) }
        }
        switch request.subject {
        case .hike(let hike): show(hike)
        case .route(let plan):
            draw(plan.drawn)
            sketch.shown = [plan.route.line]
        case .walked(_, let hike, let read):
            let walked = await read()
            if walked.isEmpty {
                // Without fixes there is only the trail to show.
                if let hike { show(hike) }
            } else {
                sketch.shown = walked
                let around = short < 90 ? .init() : hike.map { Hike.Drawn($0, other: $0.lines) } ?? .init()
                sketch.lines = [(around.other, .other), (around.otherDots, .otherDots), (walked, .walked)]
            }
        case .places(let places, let hikes):
            sketch.shown = [places]
            sketch.lines = [(hikes.flatMap(\.lines), .walk)]
        }
        return sketch
    }

    /// Where this is on a map of `.places`, points from its upper left corner.
    static func point(of place: Coordinate, among places: [Coordinate], in size: CGSize) -> CGPoint? {
        guard let bounds = MLNCoordinateBounds(around: places) else { return nil }
        let middle = middle(of: bounds)
        let world = 512 * pow(2, zoom(bounds, in: size, margin: margin(in: size)))
        return CGPoint(
            x: size.width / 2 + (place.longitude - middle.longitude) / 360 * world,
            y: size.height / 2 + (y(place.latitude) - y(middle.latitude)) * world)
    }

    private static func margin(in size: CGSize) -> Double {
        let short = min(size.width, size.height)
        return short < 90 ? 11 : short * 0.15
    }

    /// MapLibre has WebKit read the credit of each source as HTML, on the main thread and for every picture, also when it
    /// isn't shown and when there is none. That stops a list for a moment each time. No option leaves it out, so the one
    /// method for it finds nothing here. Our screens show the credit themselves (`SmallMapsCredit`, `MapCredit`).
    private static func skipCredits() {
        let selector = NSSelectorFromString("attributionInfosFromHTMLString:fontSize:linkColor:")
        guard let credits = NSClassFromString("MLNAttributionInfo"),
            let method = class_getClassMethod(credits, selector)
        else { return assertionFailure("MapLibre reads its credits another way now. See whether lists still stop.") }
        let none: @convention(block) (AnyObject, NSString?, CGFloat, UIColor?) -> NSArray = { _, _, _, _ in [] }
        method_setImplementation(method, imp_implementationWithBlock(none))
    }

    // MARK: Where the map stands, in the web's map projection, where the world is one square wide and high

    private static func y(_ latitude: Double) -> Double {
        0.5 - log(tan(.pi / 4 + latitude * .pi / 360)) / (2 * .pi)
    }

    private static func middle(of bounds: MLNCoordinateBounds) -> CLLocationCoordinate2D {
        let middle = (y(bounds.sw.latitude) + y(bounds.ne.latitude)) / 2
        return CLLocationCoordinate2D(
            latitude: atan(sinh(.pi * (1 - 2 * middle))) * 180 / .pi,
            longitude: (bounds.sw.longitude + bounds.ne.longitude) / 2)
    }

    private static func zoom(_ bounds: MLNCoordinateBounds, in size: CGSize, margin: Double) -> Double {
        let wide = (bounds.ne.longitude - bounds.sw.longitude) / 360
        let high = y(bounds.sw.latitude) - y(bounds.ne.latitude)
        let fits = min((size.width - 2 * margin) / max(wide, 1e-9), (size.height - 2 * margin) / max(high, 1e-9))
        // Closer than this there is nothing more to see.
        return min(max(log2(fits / 512), 4), 16)
    }
}

/// What is drawn on the ground of a small map.
private struct Sketch: Sendable {
    let size: CGSize
    let scale: Double
    let dark: Bool
    /// How wide the lines are, next to those of a large map.
    let thin: Double
    /// From bottom to top.
    var lines: [(lines: [[Coordinate]], look: MapLook.Line)] = []
    /// What has to fit on it.
    var shown: [[Coordinate]] = []
    var isClosed = false

    var bounds: MLNCoordinateBounds? { MLNCoordinateBounds(around: shown.joined()) }

    /// Not made on the main actor: MapLibre calls it on a queue of its own.
    nonisolated var drawing: @Sendable (MLNMapSnapshotOverlay) -> Void { { draw(on: $0) } }

    private nonisolated func draw(on map: MLNMapSnapshotOverlay) {
        // Points closer together than half a pixel can't be seen. With all of them, the longest trails took seconds.
        let least = 0.5 / scale
        for (lines, look) in lines {
            let path = UIBezierPath()
            for points in lines where points.count >= 2 {
                var last = map.point(for: points[0].location)
                path.move(to: last)
                for (index, point) in points.enumerated().dropFirst() {
                    let next = map.point(for: point.location)
                    guard index == points.count - 1 || hypot(next.x - last.x, next.y - last.y) >= least else {
                        continue
                    }
                    path.addLine(to: next)
                    last = next
                }
            }
            (path.lineCapStyle, path.lineJoinStyle) = (.round, .round)
            if look.edge > 0 {
                path.lineWidth = look.edge * thin
                MapLook.edge.side(dark: dark).setStroke()
                path.stroke()
            }
            path.lineWidth = look.width * thin
            if let dots = look.dots { path.setLineDash([0, dots * thin], count: 2, phase: 0) }
            if !look.dash.isEmpty { path.setLineDash(look.dash.map { $0 * thin }, count: look.dash.count, phase: 0) }
            look.color.side(dark: dark).setStroke()
            path.stroke()
        }
        if isClosed {
            MapLook.drawClosedSign(
                at: CGPoint(x: size.width / 2, y: size.height / 2), size: min(size.width, size.height) * 0.44,
                dark: dark)
        }
    }
}
