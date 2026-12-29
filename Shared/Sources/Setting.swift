import Foundation
import Observation
import Synchronization

/// Something the hiker can choose, kept on this device. Until they have, it is what the device says.
///
/// Whatever is made from it can be made on any thread, such as the text of a warning, and a screen that shows such a text
/// changes with it.
final class Setting<Value: Codable & Equatable & Sendable>: Observable, Sendable {
    private let key: String
    private nonisolated(unsafe) let defaults: UserDefaults
    private let start: @Sendable () -> Value
    /// Nil until the hiker has chosen.
    private let chosen: Mutex<Value?>
    private let told = Mutex<(@Sendable (Value) -> Void)?>(nil)
    private let registrar = ObservationRegistrar()

    /// - Parameter start: What it is until something is chosen. One that can't be read counts as none.
    init(_ key: String, in defaults: UserDefaults = .standard, start: @escaping @Sendable () -> Value) {
        (self.key, self.defaults, self.start) = (key, defaults, start)
        chosen = Mutex(defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) })
    }

    var value: Value {
        get {
            registrar.access(self, keyPath: \.value)
            return chosen.withLock { $0 } ?? start()
        }
        set {
            registrar.withMutation(of: self, keyPath: \.value) {
                chosen.withLock {
                    $0 = newValue
                    defaults.set(try? JSONEncoder().encode(newValue), forKey: key)
                }
            }
            told.withLock { $0 }?(newValue)
        }
    }

    /// Whether the hiker has ever chosen, here or on the other device.
    var isChosen: Bool {
        registrar.access(self, keyPath: \.value)
        return chosen.withLock { $0 != nil }
    }

    /// For whoever has to know of every change without showing it, such as the link to the watch.
    func onChange(_ tell: @escaping @Sendable (Value) -> Void) { told.withLock { $0 = tell } }
}
