import Foundation
import Observation

enum AppTab: CaseIterable {
    case today, chat, health

    var title: String {
        switch self {
        case .today: "오늘"
        case .chat: "대화"
        case .health: "건강"
        }
    }
}

struct EditorRequest: Identifiable {
    enum Target {
        case new(EntryKind, Day)
        case sleep(SleepEstimate)
        case edit(Entry)
    }

    let id = UUID()
    let target: Target

    var isNew: Bool {
        if case .new = target { true } else { false }
    }
}

@MainActor
@Observable
final class AppModel {
    private static let serverKey = "serverURL"

    var tab = AppTab.today
    var editor: EditorRequest?
    var isTyping = false
    let workout = WorkoutTracker()
    private(set) var api: APIClient?
    /// Increases when entries change, so that every screen loads them again.
    private(set) var revision = 0
    private(set) var stepsError: String?

    init() {
        api = UserDefaults.standard.url(forKey: Self.serverKey).map(APIClient.init)
    }

    /// Connects to the server and remembers it once it has answered.
    func connect(to address: String) async throws {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        let text = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let url = URL(string: text), url.host() != nil else { throw APIError.unreachable }
        let client = APIClient(baseURL: url)
        try await client.checkStatus()
        UserDefaults.standard.set(url, forKey: Self.serverKey)
        api = client
        await syncSteps()
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: Self.serverKey)
        api = nil
        tab = .today
    }

    func entriesChanged() {
        revision += 1
    }

    /// Sends a workout that could not be saved earlier.
    func sendWaitingWorkout() async {
        guard let api, await workout.sendIfConfirmed(to: api) else { return }
        entriesChanged()
    }

    /// Copies the last days of step counts from the Health app to the server, then loads every screen again.
    func syncSteps() async {
        guard let api else { return }
        defer { entriesChanged() }
        do {
            let reader = StepReader()
            try await reader.requestAccess()
            let days = try await reader.recentDays(7)
            if days.isEmpty {
                stepsError = "건강 앱에서 걸음을 읽지 못함"
            } else {
                try await api.saveSteps(days)
                stepsError = nil
            }
        } catch {
            stepsError = error.localizedDescription
        }
    }
}
