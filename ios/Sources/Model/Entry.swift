import Foundation

enum EntryKind: String, CaseIterable, Codable {
    case event, weight, sleep, exercise, meal, condition

    var title: String {
        switch self {
        case .event: "일정"
        case .weight: "몸무게"
        case .sleep: "잠"
        case .exercise: "운동"
        case .meal: "식사"
        case .condition: "컨디션"
        }
    }
}

struct Event: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
    let date: Day
    let time: String?
    let endDate: Day?
    let endTime: String?
    let note: String?

    func covers(_ day: Day) -> Bool { date <= day && day <= (endDate ?? date) }
}

struct HealthLog: Codable, Identifiable, Hashable {
    let id: Int
    let kind: EntryKind
    let date: Day
    let weightKg: Double?
    let sleepHours: Double?
    let durationMin: Double?
    let distanceKm: Double?
    let caloriesKcal: Double?
    let note: String?

    /// The value as shown in a list, such as "72.4 kg" or "달리기 5 km, 30분"
    var summary: String {
        let numbers = [
            weightKg.map { "\($0.short) kg" },
            sleepHours?.asHours,
            distanceKm.map { "\($0.short) km" },
            durationMin.map { ($0 / 60).asHours },
            caloriesKcal.map { "약 \(Int($0.rounded())) kcal" },
        ].compactMap { $0 }.joined(separator: ", ")
        switch kind {
        case .exercise: return [note, numbers.isEmpty ? nil : numbers].compactMap { $0 }.joined(separator: " ")
        case .meal, .condition: return note ?? ""
        case .event, .weight, .sleep: return numbers
        }
    }
}

enum Entry: Hashable {
    case event(Event)
    case health(HealthLog)

    var day: Day {
        switch self {
        case .event(let event): event.date
        case .health(let log): log.date
        }
    }

    var title: String {
        switch self {
        case .event(let event): event.title
        case .health(let log) where log.kind == .exercise: log.summary
        case .health(let log): "\(log.kind.title) \(log.summary)"
        }
    }

    var detail: String {
        switch self {
        case .event(let event): [day.weekdayName, event.time].compactMap { $0 }.joined(separator: " ")
        case .health: day.weekdayName
        }
    }
}

struct Change: Decodable, Identifiable, Hashable {
    enum Action: String, Decodable {
        case create, update, delete
    }

    let id: Int
    let action: Action
    /// The entry right after the change, or right before it was deleted.
    let recorded: Entry
    /// The entry as it is now, or nil if it no longer exists.
    let current: Entry?
    let isUndone: Bool
    let canUndo: Bool

    private enum CodingKeys: String, CodingKey {
        case id, entity, action, before, after, current, undoneAt, canUndo
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isEvent = try container.decode(String.self, forKey: .entity) == "event"

        func entry(_ key: CodingKeys) throws -> Entry? {
            if isEvent {
                return try container.decodeIfPresent(Event.self, forKey: key).map(Entry.event)
            }
            return try container.decodeIfPresent(HealthLog.self, forKey: key).map(Entry.health)
        }

        guard let recorded = try entry(.after) ?? entry(.before) else {
            throw DecodingError.dataCorruptedError(
                forKey: .after, in: container, debugDescription: "A change needs a before or an after"
            )
        }
        self.recorded = recorded
        id = try container.decode(Int.self, forKey: .id)
        action = try container.decode(Action.self, forKey: .action)
        current = try entry(.current)
        isUndone = try container.decodeIfPresent(String.self, forKey: .undoneAt) != nil
        canUndo = try container.decode(Bool.self, forKey: .canUndo)
    }
}

struct ChatTurn: Decodable, Identifiable {
    let id: Int
    let message: String
    let reply: String?
    let error: String?
    let changes: [Change]
}

struct DailySteps: Codable, Hashable {
    let date: Day
    let steps: Int
}

struct HealthSummary: Decodable {
    struct Metric: Decodable {
        let avg: Double?
        let min: Double?
        let max: Double?
        let sum: Double?
    }

    let count: Int
    let metrics: [String: Metric]
}
