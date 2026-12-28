import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// The iPhone tells the watch the pace from more than one thread.
struct LastWordTests {
    @Test func theLastOneSetIsTheLastOneHandedOn() async {
        let got = Mutex<[Int]>([])
        let (isHandingOn, hasNew) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let isSlow = Mutex(false)
        let word = LastWord<Int> { value in
            // The first is held up on its way, until the second has gone past it or can't.
            if value == 1, isSlow.withLock({ $0 }) {
                isHandingOn.signal()
                _ = hasNew.wait(timeout: .now() + 0.3)
            }
            got.withLock { $0.append(value) }
            if value == 2 { hasNew.signal() }
        }
        word.again()
        #expect(got.withLock { $0.isEmpty })
        word.set(1)
        isSlow.withLock { $0 = true }
        await withCheckedContinuation { done in
            let both = DispatchGroup()
            DispatchQueue.global().async(group: both) { word.again() }
            DispatchQueue.global().async(group: both) {
                isHandingOn.wait()
                word.set(2)
            }
            both.notify(queue: .global()) { done.resume() }
        }
        #expect(got.withLock { $0.last } == 2, "\(got.withLock { $0 })")
    }

    /// The pace and the units go in one word, and come from different places.
    @Test func aPartOfItChanges() {
        let got = Mutex<[[Int]]>([])
        let word = LastWord<[Int]> { value in got.withLock { $0.append(value) } }
        word.change(from: [0, 0]) { $0[0] = 1 }
        word.change(from: [0, 0]) { $0[1] = 2 }
        #expect(got.withLock { $0 } == [[1, 0], [1, 2]])
    }
}
