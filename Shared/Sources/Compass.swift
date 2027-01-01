import CoreLocation

/// Which way the top of the device points. For tests something else can say it.
@MainActor
protocol CompassSource: AnyObject {
    /// Degrees true. Nil when the device can't tell.
    var direction: Double? { get }
    func start(onTurn: @escaping () -> Void)
    func stop()
}

@MainActor
final class Compass: NSObject, @preconcurrency CLLocationManagerDelegate, CompassSource {
    private(set) var direction: Double?
    private let manager = CLLocationManager()
    private var onTurn: (() -> Void)?

    func start(onTurn: @escaping () -> Void) {
        guard CLLocationManager.headingAvailable() else { return }
        self.onTurn = onTurn
        manager.delegate = self
        manager.headingFilter = 5
        manager.startUpdatingHeading()
    }

    func stop() {
        manager.stopUpdatingHeading()
        (direction, onTurn) = (nil, nil)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        // Near a car or a magnet it can be far out, and then says so.
        let isGood = (0...45).contains(heading.headingAccuracy) && heading.trueHeading >= 0
        direction = isGood ? heading.trueHeading : nil
        onTurn?()
    }

    static var source: any CompassSource {
        #if DEBUG
            if let made = MadeUpCompass.inTheApp { return made }
        #endif
        return Compass()
    }
}

#if DEBUG
    /// A simulator has none. With `-compass 270` it points west all the time.
    @MainActor
    final class MadeUpCompass: CompassSource {
        private(set) var direction: Double?
        private var onTurn: (() -> Void)?

        func start(onTurn: @escaping () -> Void) { self.onTurn = onTurn }
        func stop() { onTurn = nil }
        func turn(to direction: Double?) {
            self.direction = direction
            onTurn?()
        }

        static var inTheApp: MadeUpCompass? {
            guard UserDefaults.standard.object(forKey: "compass") != nil else { return nil }
            let compass = MadeUpCompass()
            compass.direction = UserDefaults.standard.double(forKey: "compass")
            return compass
        }
    }
#endif
