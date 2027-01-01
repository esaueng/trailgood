import Foundation

/// What others would get of a route, or why it can't be published. All of it is worked out on the iPhone before anything is sent, and the
/// hiker sees exactly this.
public struct RouteOffer: Sendable, Hashable {
    /// The first that applies, those that matter most first.
    public enum Problem: Sendable, Hashable, CaseIterable {
        /// Nobody can read the trails around it now.
        case unread
        case closed
        /// A part isn't on a trail we know, such as one that the hiker has walked across country.
        case offTrail
        case mayBePrivate
        case notInMichigan, tooShort, tooLong
        /// Others can't be shown this name.
        case name
    }

    public let route: PublishedRoute
    public let problem: Problem?
    /// The same line, for the map.
    public let places: [Coordinate]

    /// Places closer to the rest than this are left out, m. The first that leads along the same trails is taken.
    static let tolerances = [3.0, 1.0, 0.0]

    /// The same under another ID. One that was taken back never comes again under its own, so each tap on "Publish" takes a new one.
    public var anew: RouteOffer {
        let route = PublishedRoute(
            id: PublishedRoute.newID(), name: route.name, length: route.length, line: route.line)
        return RouteOffer(route: route, problem: problem, places: places)
    }
}

extension Edition {
    /// Looks at a route as a stranger's phone will: only the thinned line, with nothing that is known here about the hiker's own way.
    @concurrent
    public func offer(_ plan: RoutePlan) async -> RouteOffer {
        let name = Route.clean(plan.route.name).precomposedStringWithCanonicalMapping
        let id = PublishedRoute.newID()
        func offer(_ places: [Coordinate], _ problem: RouteOffer.Problem?, along: RoutePlan = plan) -> RouteOffer {
            // Along the trails, as every other number of a route. The thinned line cuts the corners.
            let route = PublishedRoute(
                id: id, name: name, length: Int(along.route.length.rounded()), line: RouteLine.encode(places))
            return RouteOffer(
                route: route, problem: problem ?? (PublishedRoute.isName(name) ? nil : .name), places: places)
        }
        let whole = RouteLine.rounded(plan.route.line)
        if let problem = plan.problemForOthers { return offer(whole, problem) }
        if !whole.allSatisfy({ HikeLine.latitudes.contains($0.latitude) && HikeLine.longitudes.contains($0.longitude) })
        {
            return offer(whole, .notInMichigan)
        }
        if plan.route.length < Double(PublishedRoute.lengths.lowerBound) { return offer(whole, .tooShort) }
        var last = RouteOffer.Problem.offTrail
        for tolerance in RouteOffer.tolerances {
            let places = RouteLine.rounded(RouteLine.thinned(plan.route.line, tolerance))
            guard places.count >= 2 else { continue }
            guard plan.route.length <= Double(PublishedRoute.lengths.upperBound),
                places.count <= PublishedRoute.mostPlaces
            else {
                last = .tooLong
                continue
            }
            let theirs = await self.plan(Route(name: name, savedAt: 0, line: places))
            if let problem = theirs.problemForOthers {
                last = problem
                continue
            }
            // Another way than the one that is shown here, such as along a trail right beside it.
            guard abs(theirs.route.length - plan.route.length) <= max(0.02 * plan.route.length, 50) else { continue }
            let offer = offer(places, nil, along: theirs)
            if offer.route.length < PublishedRoute.lengths.lowerBound { return self.refused(offer, .tooShort) }
            guard offer.route.length <= PublishedRoute.lengths.upperBound else {
                last = .tooLong
                continue
            }
            // A line with more of its places is closer to that.
            guard PublishedRoute.fits(offer.route.length, places) else { continue }
            return offer
        }
        return offer(whole, last)
    }

    private func refused(_ offer: RouteOffer, _ problem: RouteOffer.Problem) -> RouteOffer {
        RouteOffer(route: offer.route, problem: problem, places: offer.places)
    }
}

extension RoutePlan {
    /// Why nobody else should be led along it.
    var problemForOthers: RouteOffer.Problem? {
        if isUnread { return .unread }
        if !closed.isEmpty || !unplaced.isEmpty { return .closed }
        // `ends` are left out of the route, so others don't get them.
        if !isReady || !own.isEmpty { return .offTrail }
        return onPrivateLand.isEmpty ? nil : .mayBePrivate
    }
}
