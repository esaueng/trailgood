import Testing

@testable import TrailKit

/// What a press of the Action button does, in every case there is.
struct ActionPressTests {
    private func hike(_ status: Hike.Access.Status = .noClosureListed, id: Hike.ID = "test") -> Hike {
        var hike = testHike()
        (hike.id, hike.access.status) = (id, status)
        return hike
    }

    private func answer(
        _ press: ActionPress = .startHike, _ hiking: ActionPress.Hiking = .none, isBusy: Bool = false,
        _ here: ActionPress.Here? = nil
    ) -> ActionPress.Answer { press.answer(hiking, isBusy: isBusy, here: here) }

    @Test func startsTheOnlyHikeThatBeginsHere() {
        #expect(answer() == .look)
        #expect(answer(.startHike, .saved) == .look)
        // What is closed on it is asked about by whoever starts it.
        for status in [Hike.Access.Status.noClosureListed, .unknown, .partlyClosed, .rerouted] {
            let hike = hike(status)
            #expect(answer(.startHike, .none, .init(hikes: [hike])) == .start(hike))
            #expect(answer(.startHike, .saved, .init(hikes: [hike])) == .start(hike))
        }
    }

    @Test func neverStartsAGuess() {
        let one = hike()
        #expect(answer(.startHike, .none, .init()) == .choose)
        #expect(answer(.startHike, .none, .init(hikes: [one, hike(id: "other")])) == .choose)
        #expect(answer(.startHike, .none, .init(hikes: [one, hike(.closed, id: "other")])) == .choose)
        // Their own route begins here too.
        #expect(answer(.startHike, .none, .init(hikes: [one], routes: 1)) == .choose)
        // Nobody can be led along that one.
        #expect(answer(.startHike, .none, .init(routes: 1)) == .choose)
        #expect(answer(.startHike, .none, .init(hikes: [hike(.closed)])) == .choose)
        #expect(answer(.startHike, .none, .init(hikes: [one], isListFirst: true)) == .choose)
    }

    /// It counts as much as a trail of ours.
    @Test func startsTheOnlyRouteThatBeginsHere() {
        var route = hike(.closed, id: "along")
        route.route = Route(name: "Mine", savedAt: 1, line: [])
        // Whether it can be walked is up to its plan, and not to the trails it uses.
        #expect(answer(.startHike, .none, .init(routes: 1, route: route)) == .start(route))
        #expect(answer(.startHike, .none, .init(routes: 1, route: route, isListFirst: true)) == .choose)
        #expect(answer(.startHike, .none, .init(routes: 2, route: route)) == .choose)
        #expect(answer(.startHike, .none, .init(hikes: [hike()], routes: 1, route: route)) == .choose)
    }

    @Test func answersNoQuestion() {
        for here in [nil, ActionPress.Here(hikes: [hike()])] {
            #expect(answer(.startHike, .none, isBusy: true, here) == .stay)
            #expect(answer(.startHike, .saved, isBusy: true, here) == .stay)
        }
    }

    /// watchOS can be behind, and take a press for the first one during a hike.
    @Test(arguments: [ActionPress.startHike, .wayBack], [true, false])
    func neverStartsASecondHike(press: ActionPress, isBusy: Bool) {
        for here in [nil, ActionPress.Here(hikes: [hike()])] {
            func answer(_ isPaused: Bool, _ isGoingBack: Bool, _ offersWayBack: Bool) -> ActionPress.Answer {
                press.answer(
                    .underWay(isPaused: isPaused, isGoingBack: isGoingBack, offersWayBack: offersWayBack),
                    isBusy: isBusy, here: here)
            }
            #expect(answer(false, false, true) == .leadBack)
            // None is known, or it leads already.
            #expect(answer(false, false, false) == .showHike)
            #expect(answer(false, true, true) == .showHike)
            for isGoingBack in [true, false] {
                for offersWayBack in [true, false] {
                    #expect(answer(true, isGoingBack, offersWayBack) == .showHike)
                }
            }
        }
    }

    /// The hike has ended on the iPhone a moment ago, and watchOS doesn't know yet.
    @Test func theWayBackOfAHikeThatIsOverStartsNone() {
        for hiking in [ActionPress.Hiking.none, .saved] {
            for here in [nil, ActionPress.Here(hikes: [hike()])] {
                #expect(answer(.wayBack, hiking, here) == .stay)
            }
        }
    }
}
