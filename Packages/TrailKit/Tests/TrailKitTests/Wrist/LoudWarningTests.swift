import Testing

@testable import TrailKit

struct LoudWarningTests {
    private enum What { case off, closed, dark }

    @Test func firstTheWholeScreenThenTheEdge() {
        var loud = LoudWarning<What>()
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
        var loud = LoudWarning<What>()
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
        var loud = LoudWarning<What>()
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
        var loud = LoudWarning<What>()
        loud.settle()
        loud.note(.off, stays: false, isSeen: true, at: 0)
        #expect(loud.look(at: 1) == .whole)
        loud.settle()
        #expect(loud.look(at: 1) == .edge && loud.rest(at: 1) == nil)
    }

    /// The clock of a watch can be set back by its iPhone.
    @Test func aClockThatIsSetBackDoesNotHoldIt() {
        var loud = LoudWarning<What>()
        loud.note(.off, stays: false, isSeen: true, at: 1000)
        loud.note(.off, stays: false, isSeen: true, at: 400)
        #expect(loud.look(at: 405) == .edge)
    }
}
