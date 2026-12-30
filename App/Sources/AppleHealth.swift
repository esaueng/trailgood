import CoreLocation
import HealthKit
import TrailKit
import WaterKit

/// Hikes in Apple Health. For these TrailGood asks only to add there and not to read. Apple Health then shows it no hike but
/// what it saved itself, which is enough to find and delete that. The heart rate is read by `HealthHearts`, once the hiker wants that.
struct AppleHealth: HealthLibrary {
    enum Access { case unavailable, notAsked, refused, allowed }

    private static let distance = HKQuantityType(.distanceWalkingRunning)
    private static let route = HKSeriesType.workoutRoute()
    /// All that a hike is made of there, and nothing else.
    private static let types: Set<HKSampleType> = [.workoutType(), distance, route]
    /// How many places go into a route at once.
    private static let batch = 1000

    private let health = HKHealthStore()

    var access: Access {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        let answers = Self.types.map(health.authorizationStatus)
        if answers.contains(.notDetermined) { return .notAsked }
        return answers.allSatisfy { $0 == .sharingAuthorized } ? .allowed : .refused
    }

    /// Brings up Apple's screen, the first time only. Throws when it is left without an answer too.
    func ask() async throws { try await health.requestAuthorization(toShare: Self.types, read: []) }

    func workouts(of hike: HikeRecording.ID) async throws -> [UUID] {
        // Without this, "not allowed to look" could pass for "not there".
        guard access == .allowed else { throw HealthObstacle.notAllowed }
        return try await clearly {
            let ours = HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [hike.uuidString])
            return try await samples(.workoutType(), ours).map(\.uuid)
        }
    }

    func save(_ hike: HikeWorkout) async throws -> UUID? {
        guard access == .allowed else { throw HealthObstacle.notAllowed }
        return try await clearly {
            // The distance is saved before the workout is, so an earlier try that was cut off can have left some.
            try await removeDistance(of: hike.id)
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .hiking
            configuration.locationType = .outdoor
            let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: nil)
            do {
                try await fill(builder, with: hike)
                return try await builder.finishWorkout()?.uuid
            } catch {
                builder.discardWorkout()
                try? await removeDistance(of: hike.id)
                throw error
            }
        }
    }

    private func fill(_ builder: HKWorkoutBuilder, with hike: HikeWorkout) async throws {
        try await builder.beginCollection(at: Date(timeIntervalSince1970: hike.start))
        try await builder.addMetadata([
            HKMetadataKeySyncIdentifier: hike.id.uuidString, HKMetadataKeySyncVersion: 1,
            HKMetadataKeyIndoorWorkout: false,
        ])
        if !hike.stretches.isEmpty {
            try await builder.addSamples(
                hike.stretches.map {
                    HKQuantitySample(
                        type: Self.distance, quantity: HKQuantity(unit: .meter(), doubleValue: $0.distance),
                        start: Date(timeIntervalSince1970: $0.from), end: Date(timeIntervalSince1970: $0.to),
                        metadata: [HKMetadataKeyExternalUUID: hike.id.uuidString])
                })
        }
        if !hike.breaks.isEmpty {
            try await builder.addWorkoutEvents(
                hike.breaks.flatMap { [Self.event(.pause, at: $0.from), Self.event(.resume, at: $0.to)] })
        }
        if hike.route.count > 1, let route = builder.seriesBuilder(for: Self.route) as? HKWorkoutRouteBuilder {
            for start in stride(from: 0, to: hike.route.count, by: Self.batch) {
                try await route.insertRouteData(
                    hike.route[start..<min(start + Self.batch, hike.route.count)].map(CLLocation.init))
            }
        }
        try await builder.endCollection(at: Date(timeIntervalSince1970: hike.end))
    }

    private static func event(_ type: HKWorkoutEventType, at time: Double) -> HKWorkoutEvent {
        HKWorkoutEvent(
            type: type, dateInterval: DateInterval(start: Date(timeIntervalSince1970: time), duration: 0),
            metadata: nil)
    }

    private func removeDistance(of hike: HikeRecording.ID) async throws {
        _ = try await health.deleteObjects(
            of: Self.distance,
            predicate: HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [hike.uuidString]))
    }

    /// With its route and distance, which would stay there otherwise.
    func remove(_ workout: UUID) async throws -> Bool {
        guard access == .allowed else { throw HealthObstacle.notAllowed }
        return try await clearly {
            guard
                let found = try await samples(.workoutType(), HKQuery.predicateForObject(with: workout), limit: 1).first
                    as? HKWorkout
            else { return false }
            let parts = HKQuery.predicateForObjects(from: found)
            // One that can't be deleted, such as a distance that the watch measured by itself, would stop all of it.
            let all = try await (samples(Self.route, parts) + samples(Self.distance, parts))
                .filter { $0.sourceRevision.source == found.sourceRevision.source }
            try await health.delete(all + [found])
            return true
        }
    }

    private func samples(
        _ type: HKSampleType, _ predicate: NSPredicate, limit: Int? = nil
    ) async throws -> [HKSample] {
        try await HKSampleQueryDescriptor(
            predicates: [.sample(type: type, predicate: predicate)], sortDescriptors: [], limit: limit
        ).result(for: health)
    }

    /// Tells apart what stops every hike from what is wrong with one.
    private func clearly<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as HKError {
            switch error.code {
            case .errorDatabaseInaccessible: throw HealthObstacle.locked
            case .errorAuthorizationDenied, .errorAuthorizationNotDetermined, .errorHealthDataUnavailable,
                .errorHealthDataRestricted:
                throw HealthObstacle.notAllowed
            default: throw error
            }
        }
    }
}

extension CLLocation {
    /// What wasn't known when it was recorded isn't known here either.
    fileprivate convenience init(_ fix: GPSFix) {
        self.init(
            coordinate: CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude),
            altitude: fix.altitude ?? 0, horizontalAccuracy: fix.horizontalAccuracy ?? -1,
            verticalAccuracy: fix.altitude == nil ? -1 : fix.verticalAccuracy ?? -1, course: fix.course ?? -1,
            courseAccuracy: fix.courseAccuracy ?? -1, speed: fix.speed ?? -1, speedAccuracy: fix.speedAccuracy ?? -1,
            timestamp: Date(timeIntervalSince1970: fix.t))
    }
}
