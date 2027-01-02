import Observation
import SwiftUI
import TrailKit

/// Which screen is open: a tab, and the pages on top of it. The sheet and the map belong to all of them.
@MainActor @Observable
final class Frame {
    enum Tab: Int, CaseIterable { case find, plan, hikes }
    enum Page: Hashable {
        case hike(Hike.ID)
        case walked(HikeRecording)
        /// The same right after the hike.
        case saved(HikeRecording)
        /// What of it goes to TrailGood, to help the map.
        case send(HikeRecording)
        case route(Route.ID)
        /// A route from a file, not saved yet.
        case opened
        /// What others would get of a route, and what became of it.
        case publish(Route.ID)
        /// The photos of a hike that other hikers may see, and those that were picked, one after the other.
        case sendPhotos(HikeRecording), checkPhotos(PhotosToSend)
        /// A route from another hiker, and those with a word in their name.
        case hikerRoute(PublishedRoute.ID), hikerRoutes(String)
        /// A route on its way, on the map.
        case draw(RouteDrawing)
        /// Settings, and what is under it.
        case settings, pace, units, kinds, warnings, health, watch, data, published, sentPhotos, help, about, licenses
        /// The maps of the regions, with one picked. Nil for the one the hiker is in.
        case maps(Region.ID?)
        /// The rain map, for a place or for where the hiker is.
        case rain(RainSpot?)
    }

    private(set) var tab = Tab.find
    private(set) var pages: [Page] = [] {
        didSet {
            // Whoever leaves the page before it is ready doesn't want to start any more, now or the next time.
            if let hike = startsAtOnce, pages.last != .hike(hike) { startsAtOnce = nil }
        }
    }
    /// Only the map is there, after a tap on it.
    var isPutAway = false
    /// How high the open page is at its lowest: its name, its numbers and its buttons. What of it are the buttons.
    var lowPage = 240.0
    var lowDock = 0.0

    /// What is happening now, over the map during a hike.
    struct Band: Equatable {
        /// Its lower edge, points from the top of the screen.
        var bottom = 0.0
        /// It is as wide as the screen, and what is in the corner goes under it.
        var isWide = false
    }
    var band = Band()
    /// A hike is under way. Its screen is over all the others until it ends, whatever opens under it meanwhile.
    private(set) var isHiking = false
    /// Something else was opened during the hike, such as a route from a file. It is shown after it.
    private var hasNew = false
    /// How high the sheet is again after the hike.
    @ObservationIgnored private var stopUnder = SheetModel.Stop.low
    /// What Find has, for the bar.
    var found = ""
    /// The row "You're at the start" is over the bar.
    var hasTrailhead = false
    /// The offer of a missing map is there instead.
    var hasOffer = false
    /// Goes up when the cursor belongs into the search field.
    var wantsToType = 0
    /// Goes up when the open page has something to show at its top.
    var wantsTop = 0
    /// The hiker wants to be on the map, but iOS doesn't tell where they are.
    var asksForLocation = false
    /// The hike to start as soon as its page is open.
    var startsAtOnce: Hike.ID?
    let sheet = SheetModel()
    let map = MapModel()
    /// How high the sheet was on each screen under the one that is open.
    @ObservationIgnored private var stops: [SheetModel.Stop] = []

    /// The route that is drawn now.
    var drawing: RouteDrawing? { if case .draw(let drawing) = pages.last { drawing } else { nil } }

    func go(to tab: Tab, at stop: SheetModel.Stop? = nil) { show(tab, [], at: stop) }

    /// Goes there from wherever the hiker is.
    func show(_ tab: Tab, _ pages: [Page], at stop: SheetModel.Stop? = nil) {
        (self.tab, self.pages, isPutAway) = (tab, pages, false)
        stops = pages.map { _ in tab == .hikes ? .tall : .half }
        hasNew = isHiking
        settle(at: stop ?? (tab == .hikes && pages.isEmpty ? .tall : sheet.opening))
    }

    func open(_ page: Page, at stop: SheetModel.Stop? = nil) {
        guard pages.last != page else { return }
        stops.append(isHiking ? stopUnder : sheet.stop)
        pages.append(page)
        isPutAway = false
        settle(at: stop ?? sheet.opening)
    }

    /// Another one in the place of the one that is open, such as after a tap on its dot.
    func turn(to page: Page) {
        guard !pages.isEmpty else { return open(page) }
        pages[pages.count - 1] = page
    }

    /// Back to the screen under it, as high as it was.
    func close() {
        guard !pages.isEmpty else { return }
        pages.removeLast()
        isPutAway = false
        settle(at: stops.popLast() ?? .half)
    }

    /// During a hike the sheet is the hike's.
    private func settle(at stop: SheetModel.Stop) {
        if isHiking { stopUnder = stop } else { sheet.settle(at: stop) }
    }

    // MARK: A hike

    func beginHike() {
        guard !isHiking else { return }
        (isHiking, isPutAway, hasNew, stopUnder) = (true, false, false, sheet.stop)
        sheet.settle(at: sheet.opensTall ? .tall : .low)
    }

    /// - Parameter saved: What is left of it. Nil when it wasn't kept, and then all is as before.
    func endHike(_ saved: HikeRecording?) {
        guard isHiking else { return }
        (isHiking, isPutAway, band) = (false, false, Band())
        if let saved {
            if hasNew { open(.saved(saved)) } else { show(.hikes, [.saved(saved)]) }
        } else {
            sheet.settle(at: stopUnder)
        }
    }
}

extension Frame.Page {
    /// It is about something else than the hills, or it is where the kind of map is chosen.
    var hasOwnMap: Bool {
        switch self {
        case .maps, .rain, .kinds: true
        default: false
        }
    }
}
