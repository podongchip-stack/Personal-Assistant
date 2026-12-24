import CoreLocation
import Observation
import OSLog

/// Measures a walk or run with GPS, also while the screen is off.
/// The workout is kept in a file until it is saved on the server, so closing the app does not lose it.
@MainActor
@Observable
final class WorkoutTracker: NSObject {
    private static let file = URL.applicationSupportDirectory.appending(path: "workout.json")
    private static let worstAccuracy: CLLocationDistance = 30
    /// Shorter moves are mostly GPS noise and would add distance while standing still.
    private static let shortestStep: CLLocationDistance = 5
    private static let highestSpeed: CLLocationSpeed = 12
    private static let secondsBetweenWrites: TimeInterval = 10

    private(set) var workout: Workout?
    private(set) var problem: String?
    private(set) var isSaving = false

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var lastLocation: CLLocation?
    @ObservationIgnored private var lastWrite = Date.distantPast
    /// What to start once the user has answered the question about location access.
    @ObservationIgnored private var pendingStart: (activity: WorkoutActivity, weightKg: Double)?
    @ObservationIgnored private let logger = Logger(subsystem: "PersonalAssistant", category: "Workout")

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.pausesLocationUpdatesAutomatically = false
        restore()
    }

    func start(_ activity: WorkoutActivity, weightKg: Double) {
        guard workout == nil else { return }
        problem = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            pendingStart = (activity, weightKg)
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            guard hasPreciseLocation() else { return }
            let now = Date.now
            workout = Workout(id: UUID(), activity: activity, weightKg: weightKg, startedAt: now, resumedAt: now)
            startUpdates()
            write()
        default:
            problem = Self.deniedMessage
        }
    }

    func pause() {
        stopUpdates()
        workout?.pause(at: .now)
        write()
    }

    func resume() {
        guard let workout, !workout.isFinished, workout.resumedAt == nil, hasPreciseLocation() else { return }
        problem = nil
        self.workout?.resumedAt = .now
        if workout.route.last?.isEmpty == false {
            self.workout?.route.append([])
        }
        startUpdates()
        write()
    }

    func finish() {
        stopUpdates()
        problem = nil
        workout?.pause(at: .now)
        workout?.isFinished = true
        write()
    }

    func discard() {
        stopUpdates()
        problem = nil
        workout = nil
        write()
    }

    /// Marks the workout as wanted and sends it. If that fails, `sendIfConfirmed` tries again later.
    func save(to api: APIClient) async -> Bool {
        guard workout?.isFinished == true else { return false }
        workout?.isConfirmed = true
        write()
        return await sendIfConfirmed(to: api)
    }

    /// Returns whether a workout was saved.
    func sendIfConfirmed(to api: APIClient) async -> Bool {
        guard let workout, workout.isConfirmed, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await api.saveWorkout(workout)
            problem = nil
            self.workout = nil
            write()
            return true
        } catch {
            problem = "\(error.localizedDescription) 운동은 휴대폰에 남아 있고, 앱을 열 때 다시 저장해요."
            return false
        }
    }

    // MARK: Location

    private static let deniedMessage = "위치를 쓸 수 없어요. 설정 > 개인정보 보호 및 보안 > 위치 서비스에서 허용해 주세요."

    private func hasPreciseLocation() -> Bool {
        guard manager.accuracyAuthorization == .fullAccuracy else {
            problem = "거리를 재려면 이 앱의 위치 설정에서 ‘정확한 위치’를 켜 주세요."
            return false
        }
        return true
    }

    private func startUpdates() {
        lastLocation = nil
        // Needs the location background mode in Info.plist.
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    private func stopUpdates() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        lastLocation = nil
    }

    private func add(_ location: CLLocation) {
        // Older locations are cached ones from before the start or the pause.
        guard var workout, let resumedAt = workout.resumedAt, location.timestamp >= resumedAt,
              (0...Self.worstAccuracy).contains(location.horizontalAccuracy)
        else { return }
        if let lastLocation {
            let step = location.distance(from: lastLocation)
            let time = location.timestamp.timeIntervalSince(lastLocation.timestamp)
            guard step >= max(Self.shortestStep, location.horizontalAccuracy / 2),
                  time > 0, step / time <= Self.highestSpeed
            else { return }
            workout.meters += step
        }
        workout.route[workout.route.count - 1].append(RoutePoint(location.coordinate))
        lastLocation = location
        problem = nil
        self.workout = workout
    }

    private func received(_ locations: [CLLocation]) {
        locations.forEach(add)
        if Date.now.timeIntervalSince(lastWrite) >= Self.secondsBetweenWrites {
            write()
        }
    }

    private func authorizationChanged() {
        let status = manager.authorizationStatus
        guard status != .notDetermined else { return }
        if let pendingStart {
            self.pendingStart = nil
            start(pendingStart.activity, weightKg: pendingStart.weightKg)
        } else if status == .denied || status == .restricted, workout?.resumedAt != nil {
            pause()
            problem = Self.deniedMessage
        }
    }

    private func failed(_ error: Error) {
        logger.error("Location failed: \(error.localizedDescription)")
        // Core Location keeps trying after any other error.
        if (error as? CLError)?.code != .denied {
            problem = "GPS 신호를 찾지 못하고 있어요."
        }
    }

    // MARK: File

    /// Writes the workout as if it were paused now, so that time after a crash is not counted.
    private func write() {
        lastWrite = .now
        do {
            guard var workout else {
                if FileManager.default.fileExists(atPath: Self.file.path) {
                    try FileManager.default.removeItem(at: Self.file)
                }
                return
            }
            workout.pause(at: .now)
            try FileManager.default.createDirectory(
                at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            // The file must stay writable while the iPhone is locked.
            try JSONEncoder().encode(workout).write(
                to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            logger.error("Workout file failed: \(error.localizedDescription)")
        }
    }

    private func restore() {
        guard FileManager.default.fileExists(atPath: Self.file.path) else { return }
        do {
            workout = try JSONDecoder().decode(Workout.self, from: Data(contentsOf: Self.file))
        } catch {
            logger.error("Workout file is unreadable: \(error.localizedDescription)")
        }
    }
}

// Core Location calls these on the main thread, because the manager was created there.
extension WorkoutTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { received(locations) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { failed(error) }
    }
}
