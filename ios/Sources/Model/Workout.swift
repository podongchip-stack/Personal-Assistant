import CoreLocation
import Foundation

enum WorkoutActivity: String, CaseIterable, Codable {
    case walk, run

    var title: String {
        switch self {
        case .walk: "걷기"
        case .run: "달리기"
        }
    }

    /// Oxygen used per metre on level ground, in ml per kg of body weight (ACSM equations).
    fileprivate var oxygenPerMeter: Double {
        switch self {
        case .walk: 0.1
        case .run: 0.2
        }
    }
}

/// A place on a route, sent to the server as [latitude, longitude].
struct RoutePoint: Codable, Hashable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        latitude = try container.decode(Double.self)
        longitude = try container.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(latitude)
        try container.encode(longitude)
    }
}

/// A walk or run that is being measured or waits to be saved.
struct Workout: Codable, Identifiable {
    let id: UUID
    let activity: WorkoutActivity
    let weightKg: Double
    let startedAt: Date
    var meters = 0.0
    /// One list of points for each stretch between pauses.
    var route: [[RoutePoint]] = [[]]
    /// Time measured before the last pause.
    var bankedSeconds = 0.0
    /// When the current stretch began, or nil while paused.
    var resumedAt: Date?
    var isFinished = false
    /// The user asked to save it, so it is sent as soon as the server can be reached.
    var isConfirmed = false

    func seconds(at date: Date) -> Double {
        bankedSeconds + (resumedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    /// An estimate from distance, time and body weight, including what the body uses at rest.
    func calories(at date: Date) -> Double {
        let restingOxygen = 3.5 * seconds(at: date) / 60
        let litersOfOxygen = (activity.oxygenPerMeter * meters + restingOxygen) * weightKg / 1000
        return litersOfOxygen * 5
    }

    /// Seconds per kilometre, once there is enough distance for it to mean something.
    func pace(at date: Date) -> Double? {
        meters >= 50 ? seconds(at: date) / (meters / 1000) : nil
    }

    mutating func pause(at date: Date) {
        bankedSeconds = seconds(at: date)
        resumedAt = nil
    }
}
