import Foundation

/// A calendar day without a time, sent to the server as "2026-12-24".
struct Day: Hashable, Comparable, Codable {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        return calendar
    }()

    static let weekdayNames = ["월", "화", "수", "목", "금", "토", "일"]

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    let start: Date

    static var today: Day { Day(.now) }

    init(_ date: Date) {
        start = Self.calendar.startOfDay(for: date)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let date = Self.formatter.date(from: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date: \(text)")
        }
        self.init(date)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    static func < (lhs: Day, rhs: Day) -> Bool { lhs.start < rhs.start }

    var text: String { Self.formatter.string(from: start) }
    var year: Int { Self.calendar.component(.year, from: start) }
    var month: Int { Self.calendar.component(.month, from: start) }
    var number: Int { Self.calendar.component(.day, from: start) }
    /// Monday is 0 and Sunday is 6.
    var weekdayIndex: Int { (Self.calendar.component(.weekday, from: start) + 5) % 7 }
    var weekdayName: String { Self.weekdayNames[weekdayIndex] + "요일" }
    var monday: Day { adding(days: -weekdayIndex) }
    var firstOfMonth: Day { adding(days: 1 - number) }

    func adding(days: Int) -> Day { adding(.day, days) }
    func adding(months: Int) -> Day { adding(.month, months) }

    private func adding(_ component: Calendar.Component, _ value: Int) -> Day {
        guard let date = Self.calendar.date(byAdding: component, value: value, to: start) else {
            preconditionFailure("The Gregorian calendar has no date \(value) \(component) from \(start)")
        }
        return Day(date)
    }
}

/// Times of day are kept as the server sends them: "15:00".
enum ClockTime {
    static func text(from date: Date) -> String {
        let parts = Day.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func date(from text: String, on day: Day) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Day.calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day.start)
    }
}
