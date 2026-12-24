import CoreMotion
import Foundation

struct SleepEstimate {
    let start: Date
    let end: Date

    /// Rounded to five minutes, because the estimate is not more exact than that.
    var hours: Double { (end.timeIntervalSince(start) / 300).rounded() * 300 / 3600 }
}

enum SleepEstimatorError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "이 기기에서는 움직임 기록을 쓸 수 없어요."
    }
}

/// Estimates sleep as the longest time the iPhone lay still during the night.
/// iOS does not tell apps when the screen was off, but it keeps seven days of motion history.
struct SleepEstimator {
    /// The night runs from 20:00 on the day before to 12:00.
    private static let nightStart: TimeInterval = -4 * 3600
    private static let nightEnd: TimeInterval = 12 * 3600
    /// A shorter movement, such as checking the time, does not end the sleep.
    private static let longestInterruption: TimeInterval = 5 * 60
    private static let shortestSleep: TimeInterval = 3 * 3600

    private struct MotionChange {
        let date: Date
        let isStill: Bool
    }

    private let manager = CMMotionActivityManager()

    /// Returns the sleep before the user woke up on `day`, or nil if there is no long still time.
    func estimate(for day: Day) async throws -> SleepEstimate? {
        guard CMMotionActivityManager.isActivityAvailable() else { throw SleepEstimatorError.unavailable }
        let night = DateInterval(
            start: day.start.addingTimeInterval(Self.nightStart),
            end: day.start.addingTimeInterval(Self.nightEnd)
        )
        let end = min(night.end, .now)
        let changes = try await motionChanges(from: night.start, to: end)
        let longest = Self.stillPeriods(changes, until: end)
            .compactMap { $0.intersection(with: night) }
            .max { $0.duration < $1.duration }
        guard let longest, longest.duration >= Self.shortestSleep else { return nil }
        return SleepEstimate(start: longest.start, end: longest.end)
    }

    private func motionChanges(from start: Date, to end: Date) async throws -> [MotionChange] {
        try await withCheckedThrowingContinuation { continuation in
            manager.queryActivityStarting(from: start, to: end, to: .main) { activities, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    let changes = (activities ?? []).map {
                        MotionChange(date: $0.startDate, isStill: $0.stationary && !$0.automotive)
                    }
                    continuation.resume(returning: changes)
                }
            }
        }
    }

    /// Each change lasts until the next one. Still periods with only a short interruption between them are joined.
    private static func stillPeriods(_ changes: [MotionChange], until end: Date) -> [DateInterval] {
        var periods: [DateInterval] = []
        for (index, change) in changes.enumerated() where change.isStill {
            let next = index + 1 < changes.count ? changes[index + 1].date : end
            guard next > change.date else { continue }
            if let last = periods.last, change.date.timeIntervalSince(last.end) <= longestInterruption {
                periods[periods.count - 1] = DateInterval(start: last.start, end: max(last.end, next))
            } else {
                periods.append(DateInterval(start: change.date, end: next))
            }
        }
        return periods
    }
}
