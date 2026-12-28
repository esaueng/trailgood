import Synchronization

/// Hands a value on to somebody who only goes by the last one they got, from whichever thread. The last one set is also the
/// last one they get.
public final class LastWord<Value: Sendable>: Sendable {
    private let value = Mutex<Value?>(nil)
    private let publish: @Sendable (Value) -> Void

    /// - Parameter publish: One at a time. It may not call back.
    public init(publish: @escaping @Sendable (Value) -> Void) { self.publish = publish }

    public func set(_ new: Value) {
        // Handed on before anybody else can: whoever read an older one is done with it by then.
        value.withLock {
            $0 = new
            publish(new)
        }
    }

    /// Changes a part of what was last set, or of `start` when nothing was, and hands that on.
    public func change(from start: Value, _ change: (inout Value) -> Void) {
        value.withLock {
            var new = $0 ?? start
            change(&new)
            $0 = new
            publish(new)
        }
    }

    /// Hands on the same once more, such as when nobody was there before. Nothing before one is set.
    public func again() {
        value.withLock { if let value = $0 { publish(value) } }
    }
}
