import Foundation

enum APIError: LocalizedError {
    case status(Int)
    case unreachable

    var errorDescription: String? {
        switch self {
        case .status(404): "이미 지워진 기록이에요."
        case .status(409): "그 뒤에 바뀐 내용이 있어서 취소할 수 없어요."
        case .status(422): "입력한 값을 다시 확인해 주세요."
        case .status(502): "답을 만들지 못했어요. PC에서 Ollama가 켜져 있는지 확인해 주세요."
        case .status(let code): "서버에서 문제가 생겼어요. (\(code))"
        case .unreachable: "서버에 연결할 수 없어요. PC와 Tailscale이 켜져 있는지 확인해 주세요."
        }
    }
}

/// Values for creating or changing an event. Empty fields are sent as null, which clears them.
struct EventBody: Encodable {
    var title: String
    var date: Day
    var time: String?
    var endDate: Day?
    var endTime: String?
    var note: String?

    private enum CodingKeys: String, CodingKey {
        case title, date, time, endDate, endTime, note
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(date, forKey: .date)
        try container.encode(time, forKey: .time)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(endTime, forKey: .endTime)
        try container.encode(note, forKey: .note)
    }
}

/// Values for creating or changing a health entry. The kind is only sent when creating.
struct HealthLogBody: Encodable {
    var kind: EntryKind?
    var date: Day
    var weightKg: Double?
    var sleepHours: Double?
    var durationMin: Double?
    var distanceKm: Double?
    var caloriesKcal: Double?
    var note: String?

    private enum CodingKeys: String, CodingKey {
        case kind, date, weightKg, sleepHours, durationMin, distanceKm, caloriesKcal, note
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encode(date, forKey: .date)
        try container.encode(weightKg, forKey: .weightKg)
        try container.encode(sleepHours, forKey: .sleepHours)
        try container.encode(durationMin, forKey: .durationMin)
        try container.encode(distanceKm, forKey: .distanceKm)
        try container.encode(caloriesKcal, forKey: .caloriesKcal)
        try container.encode(note, forKey: .note)
    }
}

/// A measured workout, rounded and kept within what the server accepts.
private struct WorkoutBody: Encodable {
    let date: Day
    let note: String
    let durationMin: Double
    let distanceKm: Double?
    let caloriesKcal: Double?
    let route: [[RoutePoint]]

    init(_ workout: Workout) {
        // A finished workout is paused, so the time no longer depends on the date given here.
        let end = Date.now
        date = Day(workout.startedAt)
        note = workout.activity.title
        durationMin = min(max((workout.seconds(at: end) / 6).rounded() / 10, 0.1), 1440)
        distanceKm = workout.meters >= 10 ? (workout.meters / 10).rounded() / 100 : nil
        let calories = workout.calories(at: end).rounded()
        caloriesKcal = calories > 0 ? min(calories, 20_000) : nil
        route = workout.route.filter { !$0.isEmpty }
    }
}

struct APIClient {
    let baseURL: URL

    /// The model may need to load first, which takes up to two minutes.
    private static let chatTimeout: TimeInterval = 300
    private static let timeout: TimeInterval = 15

    func checkStatus() async throws {
        try await perform("GET", "status")
    }

    func events(from start: Day, to end: Day) async throws -> [Event] {
        try await get("events", ["start": start.text, "end": end.text])
    }

    func createEvent(_ body: EventBody) async throws {
        try await perform("POST", "events", body: body)
    }

    func updateEvent(_ id: Int, _ body: EventBody) async throws {
        try await perform("PATCH", "events/\(id)", body: body)
    }

    func healthLogs(from start: Day, to end: Day, kind: EntryKind? = nil) async throws -> [HealthLog] {
        var query = ["start": start.text, "end": end.text]
        query["kind"] = kind?.rawValue
        return try await get("health-logs", query)
    }

    func createHealthLog(_ body: HealthLogBody) async throws {
        try await perform("POST", "health-logs", body: body)
    }

    func updateHealthLog(_ id: Int, _ body: HealthLogBody) async throws {
        try await perform("PATCH", "health-logs/\(id)", body: body)
    }

    /// Saves a workout under its own id, so sending it again does not add it twice.
    func saveWorkout(_ workout: Workout) async throws {
        try await perform("PUT", "workouts/\(workout.id.uuidString)", body: WorkoutBody(workout))
    }

    /// The route is empty if the entry was not measured with GPS.
    func route(of log: HealthLog) async throws -> [[RoutePoint]] {
        try await get("health-logs/\(log.id)/route", [:])
    }

    func delete(_ entry: Entry) async throws {
        switch entry {
        case .event(let event): try await perform("DELETE", "events/\(event.id)")
        case .health(let log): try await perform("DELETE", "health-logs/\(log.id)")
        }
    }

    /// `kind` is an entry kind or "steps".
    func summary(of kind: String, from start: Day, to end: Day) async throws -> HealthSummary {
        try await get("health-logs/summary", ["kind": kind, "start": start.text, "end": end.text])
    }

    func steps(from start: Day, to end: Day) async throws -> [DailySteps] {
        try await get("steps", ["start": start.text, "end": end.text])
    }

    func saveSteps(_ days: [DailySteps]) async throws {
        try await perform("PUT", "steps", body: days)
    }

    func chat() async throws -> [ChatTurn] {
        try await get("chat", [:])
    }

    func send(_ message: String) async throws -> ChatTurn {
        let data = try await perform("POST", "chat", body: ["message": message], timeout: Self.chatTimeout)
        return try decode(data)
    }

    /// Starts a new conversation. Saved entries stay.
    func resetChat() async throws {
        try await perform("POST", "chat/reset")
    }

    func undo(_ change: Change) async throws {
        try await perform("POST", "changes/\(change.id)/undo")
    }

    private func get<Response: Decodable>(_ path: String, _ query: [String: String]) async throws -> Response {
        try decode(await perform("GET", path, query: query))
    }

    private func decode<Response: Decodable>(_ data: Data) throws -> Response {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Response.self, from: data)
    }

    @discardableResult
    private func perform(
        _ method: String,
        _ path: String,
        query: [String: String] = [:],
        body: (any Encodable)? = nil,
        timeout: TimeInterval = Self.timeout
    ) async throws -> Data {
        var url = baseURL.appending(path: path)
        if !query.isEmpty {
            url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let body {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw APIError.unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw APIError.unreachable }
        guard (200..<300).contains(status) else { throw APIError.status(status) }
        return data
    }
}
