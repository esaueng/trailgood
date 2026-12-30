import Testing

@testable import TrailKit

struct LoudWarningTests {
    private enum What { case off, closed, dark }
    private enum Part { case stayOff, nearby }
    private typealias Loud = LoudWarning<What, Part>

    @Test func firstTheWholeScreenThenTheEdge() {
        var loud = Loud()
        #expect(loud.look(at: 0) == .none && loud.rest(at: 0) == nil)
        loud.note(.off, stays: false, isSeen: true, at: 10)
        #expect(loud.look(at: 10) == .whole && loud.look(at: 14.9) == .whole && loud.rest(at: 12) == 3)
        #expect(loud.look(at: 15) == .edge)
        // The words go on changing, and it is still the same warning.
        loud.note(.off, stays: false, isSeen: true, at: 12)
        #expect(loud.look(at: 15) == .edge)
        loud.note(.off, stays: false, isSeen: true, at: 60)
        #expect(loud.look(at: 61) == .edge)
        loud.note(nil, stays: false, isSeen: true, at: 70)
        #expect(loud.look(at: 70) == .none)
        // The next time it is new again.
        loud.note(.off, stays: false, isSeen: true, at: 80)
        #expect(loud.look(at: 81) == .whole)
    }

    /// With the wrist down it waits.
    @Test func waitsUntilItIsSeen() {
        var loud = Loud()
        loud.note(.off, stays: false, isSeen: false, at: 0)
        #expect(loud.look(at: 600) == .whole && loud.rest(at: 600) == nil)
        loud.note(.off, stays: false, isSeen: true, at: 600)
        #expect(loud.look(at: 603) == .whole)
        // Looked at for three seconds only, so it begins again.
        loud.note(.off, stays: false, isSeen: false, at: 603)
        loud.note(.off, stays: false, isSeen: true, at: 700)
        #expect(loud.look(at: 703) == .whole && loud.look(at: 705) == .edge)
        // Seen once for long enough, it doesn't come back.
        loud.note(.off, stays: false, isSeen: false, at: 706)
        #expect(loud.look(at: 707) == .edge)
        loud.note(.off, stays: false, isSeen: true, at: 800)
        #expect(loud.look(at: 800) == .edge)
    }

    @Test func aClosedPartStays() {
        var loud = Loud()
        loud.note(.closed, stays: true, isSeen: true, at: 0)
        #expect(loud.look(at: 3600) == .whole && loud.rest(at: 1) == nil)
        loud.note(.closed, stays: true, isSeen: false, at: 3601)
        loud.note(.closed, stays: true, isSeen: true, at: 3700)
        #expect(loud.look(at: 3800) == .whole)
        loud.settle()
        #expect(loud.look(at: 3800) == .edge)
        // Whatever comes after it has the whole screen too.
        loud.note(.dark, stays: false, isSeen: true, at: 3801)
        #expect(loud.look(at: 3801) == .whole)
        loud.note(.closed, stays: true, isSeen: true, at: 3802)
        #expect(loud.look(at: 3900) == .whole)
    }

    @Test func aTapIsEnough() {
        var loud = Loud()
        loud.settle()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        #expect(loud.look(at: 1) == .whole)
        loud.settle()
        #expect(loud.look(at: 1) == .edge && loud.rest(at: 1) == nil)
    }

    /// The clock of a watch can be set back by its iPhone.
    @Test func aClockThatIsSetBackDoesNotHoldIt() {
        var loud = Loud()
        loud.note(.off, stays: false, isSeen: true, at: 1000)
        loud.note(.off, stays: false, isSeen: true, at: 400)
        #expect(loud.look(at: 405) == .edge)
    }

    /// Off the trail it can turn out later that the way there goes past a closed part.
    @Test func aClosedPartThatComesLaterHasTheWholeScreenToo() {
        var loud = Loud()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        #expect(loud.look(at: 20) == .edge)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 20)
        #expect(loud.look(at: 20) == .whole && loud.look(at: 24.9) == .whole && loud.rest(at: 21) == 4)
        #expect(loud.look(at: 25) == .edge)
        // Another one is news as well.
        loud.note(.off, adding: .nearby, stays: false, isSeen: true, at: 40)
        #expect(loud.look(at: 44) == .whole && loud.look(at: 45) == .edge)
        // That it isn't so any more is no news.
        loud.note(.off, stays: false, isSeen: true, at: 50)
        #expect(loud.look(at: 50) == .edge)
    }

    /// It has all of its time, though the warning itself was half read.
    @Test func aClosedPartHasAllOfItsTime() {
        var loud = Loud()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 4)
        #expect(loud.look(at: 8.9) == .whole && loud.look(at: 9) == .edge)
        // Nobody has seen it with the wrist down.
        loud = Loud()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        loud.note(.off, stays: false, isSeen: false, at: 10)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: false, at: 20)
        #expect(loud.look(at: 500) == .whole)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 500)
        #expect(loud.look(at: 504) == .whole && loud.look(at: 505) == .edge)
    }

    /// Right at the border it comes and goes with every fix.
    @Test(arguments: [1.0, 3, 7]) func atTheBorderItIsLoudOnce(every step: Double) {
        var loud = Loud()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        var (now, times, total) = (10.0, 0, 0.0)
        var last = loud.look(at: now)
        #expect(last == .edge)
        for i in 0..<200 {
            loud.note(.off, adding: i.isMultiple(of: 2) ? .stayOff : nil, stays: false, isSeen: true, at: now)
            for part in 0..<10 {
                let look = loud.look(at: now + step * Double(part) / 10)
                if look == .whole { total += step / 10 }
                if look == .whole, last == .edge { times += 1 }
                last = look
            }
            now += step
        }
        // Its five seconds, and what of the warning without it came in between.
        #expect((1...2).contains(times) && total >= 4.9 && total <= 10.1, "\(times) times, \(total) s")
    }

    @Test func aClosedPartThatWasGoneForLongIsNews() {
        var loud = Loud()
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 0)
        loud.note(.off, stays: false, isSeen: true, at: 100)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 150)
        #expect(loud.look(at: 150) == .edge)
        loud.note(.off, stays: false, isSeen: true, at: 160)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 221)
        #expect(loud.look(at: 221) == .whole)
        // Read with a tap, it is read.
        loud.settle()
        loud.note(.off, stays: false, isSeen: true, at: 222)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 223)
        #expect(loud.look(at: 223) == .edge)
        // And the next time off the trail it is new.
        loud.note(nil, stays: false, isSeen: true, at: 224)
        loud.note(.off, adding: .stayOff, stays: false, isSeen: true, at: 225)
        #expect(loud.look(at: 225) == .whole)
    }
}
