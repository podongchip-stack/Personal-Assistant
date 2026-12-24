import SwiftUI

/// Adds an entry by hand or changes a saved one.
struct EditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private let editedEntry: Entry?

    @State private var kind: EntryKind
    @State private var date: Date
    /// The title, note or number that matters most for each kind.
    @State private var mainTexts: [EntryKind: String]
    @State private var time: Date?
    @State private var endDate: Date?
    @State private var endTime: Date?
    @State private var duration = ""
    @State private var distance = ""
    @State private var calories = ""
    @State private var route: [[RoutePoint]] = []
    @State private var note = ""

    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var asksToDelete = false
    @State private var savedCount = 0
    @FocusState private var isMainFocused: Bool

    init(target: EditorRequest.Target) {
        var kind = EntryKind.event
        var day = Day.today
        var mainTexts: [EntryKind: String] = [:]
        var editedEntry: Entry?

        switch target {
        case .new(let newKind, let newDay):
            kind = newKind
            day = newDay
        case .sleep(let estimate):
            kind = .sleep
            mainTexts[.sleep] = estimate.hours.short
        case .edit(let entry):
            editedEntry = entry
            day = entry.day
            switch entry {
            case .event(let event):
                mainTexts[.event] = event.title
                _time = State(initialValue: event.time.flatMap { ClockTime.date(from: $0, on: event.date) })
                _endDate = State(initialValue: event.endDate?.start)
                _endTime = State(initialValue: event.endTime.flatMap { ClockTime.date(from: $0, on: event.date) })
                _note = State(initialValue: event.note ?? "")
            case .health(let log):
                kind = log.kind
                switch log.kind {
                case .weight: mainTexts[kind] = log.weightKg?.short
                case .sleep: mainTexts[kind] = log.sleepHours?.short
                case .event, .exercise, .meal, .condition: mainTexts[kind] = log.note
                }
                _duration = State(initialValue: log.durationMin?.short ?? "")
                _distance = State(initialValue: log.distanceKm?.short ?? "")
                _calories = State(initialValue: log.caloriesKcal?.short ?? "")
                if log.kind == .weight || log.kind == .sleep {
                    _note = State(initialValue: log.note ?? "")
                }
            }
        }
        self.editedEntry = editedEntry
        _kind = State(initialValue: kind)
        _date = State(initialValue: day.start)
        _mainTexts = State(initialValue: mainTexts)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if editedEntry == nil {
                Rule(weight: 2)
                    .padding(.top, 8)
                UnderlinePicker(values: EntryKind.allCases, selection: $kind.animation(Motion.slide), title: \.title)
                    .padding(.vertical, 6)
                Rule(color: .hairline)
            } else {
                Rule(weight: 2)
                    .padding(.top, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    mainField
                    if !route.isEmpty {
                        RouteMap(route: route)
                            .frame(height: 260)
                            .padding(.top, 16)
                            .transition(Motion.fold)
                    }
                    fields
                    if editedEntry != nil {
                        Button("지우기") { asksToDelete = true }
                            .foregroundStyle(Color.sunday)
                            .frame(minHeight: 56)
                    }
                }
                .padding(.top, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Color.sunday)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .transition(Motion.rise)
            }
            Button(action: save) {
                Text("저장")
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isSaving)
            .padding(.bottom, 12)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .background(Color.ground)
        .tint(Color.primary)
        .sensoryFeedback(.success, trigger: savedCount)
        .confirmationDialog("이 기록을 지울까요?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("지우기", role: .destructive, action: delete)
        }
        .onAppear {
            isMainFocused = editedEntry == nil
        }
        .task { await loadRoute() }
    }

    private var header: some View {
        ZStack {
            Text(editedEntry == nil ? "직접 추가" : "\(kind.title) 수정")
                .font(.headline)
            HStack {
                Button("닫기") { dismiss() }
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                Spacer()
            }
        }
    }

    // MARK: Fields

    private var isNumber: Bool { kind == .weight || kind == .sleep }

    private var question: String {
        switch kind {
        case .event: "무슨 일정인가요"
        case .weight: "몸무게"
        case .sleep: "잔 시간"
        case .exercise: "무슨 운동인가요"
        case .meal: "무엇을 먹었나요"
        case .condition: "몸 상태가 어떤가요"
        }
    }

    private var unit: String? {
        switch kind {
        case .weight: "kg"
        case .sleep: "시간"
        case .event, .exercise, .meal, .condition: nil
        }
    }

    private var mainText: Binding<String> {
        Binding(
            get: { mainTexts[kind] ?? "" },
            set: { mainTexts[kind] = $0 }
        )
    }

    private var mainField: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField(isNumber ? "0" : "", text: mainText)
                    .font(.system(size: 36, weight: .bold))
                    .keyboardType(isNumber ? .decimalPad : .default)
                    .focused($isMainFocused)
                    .accessibilityLabel(question)
                if let unit {
                    Text(unit)
                        .font(.title3)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 66)
            Rule()
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            row("날짜") {
                DatePicker("날짜", selection: $date, displayedComponents: .date)
                    .labelsHidden()
            }
            if kind == .event {
                optionalPicker("시작", value: $time, components: .hourAndMinute) { nextHour }
                optionalPicker("끝", value: $endTime, components: .hourAndMinute) {
                    (time ?? nextHour).addingTimeInterval(3600)
                }
                optionalPicker("끝나는 날", value: $endDate, components: .date) {
                    Day(date).adding(days: 1).start
                }
            }
            if kind == .exercise {
                numberRow("시간", unit: "분", text: $duration)
                numberRow("거리", unit: "km", text: $distance)
                numberRow("칼로리", unit: "kcal", text: $calories)
            }
            if kind == .event || isNumber {
                row("메모") {
                    TextField("없음", text: $note, axis: .vertical)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1...4)
                }
            }
        }
        .clipped()
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(title)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer(minLength: 0)
                content()
            }
            .frame(minHeight: 56)
            Rule(color: .hairline.opacity(0.6))
        }
        .transition(Motion.fold)
    }

    private func numberRow(_ title: String, unit: String, text: Binding<String>) -> some View {
        row(title) {
            TextField("없음", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .fontWeight(.semibold)
            if !text.wrappedValue.isEmpty {
                Text(unit)
            }
        }
    }

    private func optionalPicker(
        _ title: String,
        value: Binding<Date?>,
        components: DatePickerComponents,
        initial: @escaping () -> Date
    ) -> some View {
        row(title) {
            if let current = value.wrappedValue {
                DatePicker(
                    title,
                    selection: Binding(get: { current }, set: { value.wrappedValue = $0 }),
                    displayedComponents: components
                )
                .labelsHidden()
                Button {
                    withAnimation(Motion.slide) { value.wrappedValue = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("\(title) 지우기")
            } else {
                Button {
                    withAnimation(Motion.slide) { value.wrappedValue = initial() }
                } label: {
                    Text("없음")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 88, minHeight: 44, alignment: .trailing)
                        .contentShape(.rect)
                }
            }
        }
    }

    private var nextHour: Date {
        Day.calendar.dateInterval(of: .hour, for: .now)?.end ?? .now
    }

    private func loadRoute() async {
        guard let api = app.api, case .health(let log) = editedEntry, log.kind == .exercise else { return }
        do {
            let loaded = try await api.route(of: log)
            withAnimation(Motion.unfold) { route = loaded }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Saving

    private struct InputError: LocalizedError {
        let errorDescription: String?
    }

    private func save() {
        guard let api = app.api else { return }
        run {
            if kind == .event {
                let body = try eventBody()
                if case .event(let event) = editedEntry {
                    try await api.updateEvent(event.id, body)
                } else {
                    try await api.createEvent(body)
                }
            } else {
                var body = try healthLogBody()
                if case .health(let log) = editedEntry {
                    body.kind = nil
                    try await api.updateHealthLog(log.id, body)
                } else {
                    try await api.createHealthLog(body)
                }
            }
        }
    }

    private func delete() {
        guard let api = app.api, let editedEntry else { return }
        run { try await api.delete(editedEntry) }
    }

    /// Runs a request, then closes the editor or shows what went wrong.
    private func run(_ request: @escaping () async throws -> Void) {
        isSaving = true
        Task {
            do {
                try await request()
                savedCount += 1
                app.entriesChanged()
                dismiss()
            } catch {
                withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
            }
            isSaving = false
        }
    }

    private func eventBody() throws -> EventBody {
        guard let title = filled(mainTexts[.event]) else {
            throw InputError(errorDescription: "일정 이름을 적어 주세요.")
        }
        if endTime != nil, time == nil {
            throw InputError(errorDescription: "끝나는 시각이 있으면 시작 시각도 정해 주세요.")
        }
        return EventBody(
            title: title,
            date: Day(date),
            time: time.map(ClockTime.text(from:)),
            endDate: endDate.map(Day.init),
            endTime: endTime.map(ClockTime.text(from:)),
            note: filled(note)
        )
    }

    private func healthLogBody() throws -> HealthLogBody {
        var body = HealthLogBody(kind: kind, date: Day(date))
        let main = filled(mainTexts[kind])
        switch kind {
        case .weight:
            body.weightKg = try number(main, name: "몸무게")
            body.note = filled(note)
        case .sleep:
            body.sleepHours = try number(main, name: "잔 시간")
            body.note = filled(note)
        case .exercise:
            body.note = main
            body.durationMin = try filled(duration).map { try number($0, name: "운동 시간") }
            body.distanceKm = try filled(distance).map { try number($0, name: "거리") }
            body.caloriesKcal = try filled(calories).map { try number($0, name: "소모 열량") }
            if body.note == nil, body.durationMin == nil, body.distanceKm == nil, body.caloriesKcal == nil {
                throw InputError(errorDescription: "어떤 운동인지 적어 주세요.")
            }
        case .event, .meal, .condition:
            guard let main else { throw InputError(errorDescription: "내용을 적어 주세요.") }
            body.note = main
        }
        return body
    }

    private func number(_ text: String?, name: String) throws -> Double {
        guard let value = text.flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }), value > 0 else {
            throw InputError(errorDescription: "\(name)을 숫자로 적어 주세요.")
        }
        return value
    }

    private func filled(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
