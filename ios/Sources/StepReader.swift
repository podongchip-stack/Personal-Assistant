import Foundation
import HealthKit

struct DailySteps: Identifiable {
    let date: Date
    let steps: Int

    var id: Date { date }
}

enum StepReaderError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "이 기기에서는 건강 데이터를 쓸 수 없어요."
    }
}

/// Reads daily step counts from the Health app. It never writes to it.
struct StepReader {
    private let store = HKHealthStore()
    private let stepType = HKQuantityType(.stepCount)

    func requestAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw StepReaderError.unavailable }
        try await store.requestAuthorization(toShare: [], read: [stepType])
    }

    /// Returns the days that have data, oldest first.
    /// HealthKit does not say when the user denied access: the result is just empty.
    func recentDays(_ count: Int) async throws -> [DailySteps] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: 1 - count, to: today)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: stepType,
                predicate: HKQuery.predicateForSamples(withStart: start, end: nil)
            ),
            options: .cumulativeSum,
            anchorDate: today,
            intervalComponents: DateComponents(day: 1)
        )
        return try await query.result(for: store).statistics().compactMap { day in
            guard let sum = day.sumQuantity() else { return nil }
            return DailySteps(date: day.startDate, steps: Int(sum.doubleValue(for: .count())))
        }
    }
}
