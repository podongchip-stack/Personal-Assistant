import OSLog
import SwiftUI

struct TodayView: View {
    private struct WeekData {
        var events: [Event]
        var logs: [HealthLog]
        var steps: [DailySteps]
    }

    private struct LoadKey: Hashable {
        let monday: Day
        let revision: Int
    }

    let zoom: Namespace.ID

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var selected = Day.today
    /// The day the app was last used on, to notice that a new day has started.
    @State private var lastActiveDay = Day.today
    @State private var movesForward = true
    /// Loaded weeks by their Monday, so that moving between days never waits.
    @State private var weeks: [Day: WeekData] = [:]
    @State private var errorMessage: String?
    @State private var sleepEstimate: SleepEstimate?

    private let logger = Logger(subsystem: "PersonalAssistant", category: "Today")

    private var week: WeekData? { weeks[selected.monday] }
    private var events: [Event] { week?.events.filter { $0.covers(selected) } ?? [] }
    private var logs: [HealthLog] { week?.logs.filter { $0.date == selected } ?? [] }
    private var steps: Int? { week?.steps.first { $0.date == selected }?.steps }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rule(weight: 2)
                .padding(.horizontal, 24)
                .padding(.top, 14)
            WeekStrip(selected: selected, select: select)
            Rule(color: .hairline)
                .padding(.horizontal, 24)
            ScrollView {
                dayContent
                    .id(selected)
                    .transition(Motion.page(forward: movesForward))
            }
            .refreshable { await app.syncSteps() }
            .clipped()
        }
        .sensoryFeedback(.selection, trigger: selected)
        .task(id: LoadKey(monday: selected.monday, revision: app.revision)) { await load() }
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            if lastActiveDay != .today {
                lastActiveDay = .today
                select(.today)
            }
            Task { await estimateSleep() }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline, spacing: 14) {
            Text(selected.number, format: .number)
                .font(.system(size: 92, weight: .bold))
                .tracking(-5)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(selected.number)))
            VStack(alignment: .leading, spacing: 1) {
                Text(selected.weekdayName)
                    .font(.title3.bold())
                    .foregroundStyle(Color.weekday(selected.weekdayIndex))
                Text(verbatim: "\(selected.year)년 \(selected.month)월")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .contentTransition(.opacity)
            Spacer()
            Button {
                app.editor = EditorRequest(target: .new(.event, selected))
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: "add", in: zoom)
            .accessibilityLabel("직접 추가")
        }
        .frame(height: 84)
        .padding(.leading, 24)
        .padding(.trailing, 14)
        .padding(.top, 8)
        .contentShape(.rect)
        .onTapGesture { select(.today) }
    }

    private var dayContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(Color.sunday)
                    .padding(.vertical, 14)
            }
            if selected == .today {
                TimelineView(.everyMinute) { context in
                    schedule(now: Self.clock(context.date))
                }
            } else {
                schedule(now: nil)
            }
            Rule(weight: 2)
                .padding(.top, 14)
            health
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }

    // MARK: Schedule

    @ViewBuilder
    private func schedule(now: String?) -> some View {
        let nextIndex = now.map { now in events.firstIndex { ($0.time ?? "") > now } ?? events.count }
        VStack(spacing: 0) {
            if events.isEmpty, week != nil {
                Text("일정 없음")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            }
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                if let now, index == nextIndex {
                    nowLine(now)
                } else if index > 0 {
                    Rule(color: .hairline.opacity(0.6))
                }
                eventRow(event, isPast: nextIndex.map { index < $0 && event.time != nil } ?? false)
            }
            if let now, !events.isEmpty, nextIndex == events.count {
                nowLine(now)
            }
        }
    }

    private func nowLine(_ now: String) -> some View {
        HStack(spacing: 16) {
            Text(now)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .frame(width: 52, alignment: .leading)
            Rule(color: .sunday)
        }
        .foregroundStyle(Color.sunday)
        .frame(height: 16)
        .accessibilityLabel("지금 \(now)")
    }

    private func eventRow(_ event: Event, isPast: Bool) -> some View {
        Button {
            app.editor = EditorRequest(target: .edit(.event(event)))
        } label: {
            HStack(spacing: 16) {
                Text(event.time ?? "종일")
                    .fontWeight(isPast ? .regular : .semibold)
                    .monospacedDigit()
                    .frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .fontWeight(isPast ? .regular : .semibold)
                    if let note = event.note {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isPast ? .secondary : .primary)
            .padding(.vertical, 8)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Health

    private var health: some View {
        VStack(spacing: 0) {
            ForEach(EntryKind.allCases.filter { $0 != .event }, id: \.self) { kind in
                let entries = logs.filter { $0.kind == kind }
                if entries.isEmpty, kind == .sleep, selected == .today, week != nil, let sleepEstimate {
                    estimateRow(sleepEstimate)
                } else if entries.isEmpty {
                    healthRow(kind.title, value: nil) {
                        app.editor = EditorRequest(target: .new(kind, selected))
                    }
                }
                ForEach(entries) { log in
                    healthRow(kind.title, value: log.summary) {
                        app.editor = EditorRequest(target: .edit(.health(log)))
                    }
                }
                Rule(color: .hairline.opacity(0.6))
            }
            HStack {
                Text("걸음")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if let steps {
                    Text("\(steps.formatted())걸음")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(steps)))
                } else {
                    Text(selected == .today ? app.stepsError ?? "아직 없음" : "없음")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 46)
        }
    }

    private func healthRow(_ title: String, value: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let value {
                    Text(value)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                } else {
                    Text("아직 없음")
                        .font(.subheadline)
                        .underline()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Offers the sleep estimated from the iPhone's motion. Nothing is saved until the user agrees.
    private func estimateRow(_ estimate: SleepEstimate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("잠, 휴대폰으로 추정")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("\(Self.clock(estimate.start)) – \(Self.clock(estimate.end)), \(estimate.hours.asHours)")
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            Button("고치기") {
                app.editor = EditorRequest(target: .sleep(estimate))
            }
            .frame(minHeight: 44)
            Button("맞아요") {
                Task { await save(estimate) }
            }
            .fontWeight(.semibold)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
    }

    // MARK: Actions

    private func select(_ day: Day) {
        guard day != selected else { return }
        // The page that leaves keeps the direction it was last drawn with, so set the direction first.
        movesForward = day > selected
        Task {
            withAnimation(Motion.slide) { selected = day }
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        let monday = selected.monday
        let sunday = monday.adding(days: 6)
        do {
            async let events = api.events(from: monday, to: sunday)
            async let logs = api.healthLogs(from: monday, to: sunday)
            async let steps = api.steps(from: monday, to: sunday)
            let data = try await WeekData(events: events, logs: logs, steps: steps)
            withAnimation(Motion.unfold) {
                weeks[monday] = data
                errorMessage = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
        }
    }

    private func estimateSleep() async {
        do {
            sleepEstimate = try await SleepEstimator().estimate(for: .today)
        } catch {
            // Sleep can still be entered by hand, so the row just stays empty.
            logger.error("Sleep estimate failed: \(error.localizedDescription)")
        }
    }

    private func save(_ estimate: SleepEstimate) async {
        guard let api = app.api else { return }
        do {
            try await api.createHealthLog(HealthLogBody(kind: .sleep, date: .today, sleepHours: estimate.hours))
            app.entriesChanged()
        } catch {
            withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
        }
    }

    private static func clock(_ date: Date) -> String {
        ClockTime.text(from: date)
    }
}

/// One week per page. The page follows the finger and the underline slides to the selected day.
private struct WeekStrip: View {
    private static let weeks = (-104...104).map { Day.today.monday.adding(days: $0 * 7) }

    let selected: Day
    let select: (Day) -> Void

    @State private var week: Day?
    @Namespace private var namespace

    init(selected: Day, select: @escaping (Day) -> Void) {
        self.selected = selected
        self.select = select
        _week = State(initialValue: selected.monday)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Self.weeks, id: \.self) { monday in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { index in
                            dayButton(monday.adding(days: index))
                        }
                    }
                    .padding(.horizontal, 24)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $week)
        .frame(height: 68)
        .onChange(of: week) {
            guard let week, week != selected.monday else { return }
            select(week.adding(days: selected.weekdayIndex))
        }
        .onChange(of: selected) {
            guard week != selected.monday else { return }
            withAnimation(Motion.slide) { week = selected.monday }
        }
    }

    private func dayButton(_ day: Day) -> some View {
        Button {
            select(day)
        } label: {
            VStack(spacing: 3) {
                Text(Day.weekdayNames[day.weekdayIndex])
                    .font(.caption)
                Text(day.number, format: .number)
                    .font(.system(size: 18, weight: day == selected ? .bold : .regular))
                    .monospacedDigit()
                ZStack {
                    if day == selected {
                        Rule(weight: 3)
                            .matchedGeometryEffect(id: "selected", in: namespace)
                    }
                }
                .frame(width: 20, height: 3)
            }
            .foregroundStyle(Color.weekday(day.weekdayIndex))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.month)월 \(day.number)일 \(day.weekdayName)")
        .accessibilityAddTraits(day == selected ? .isSelected : [])
    }
}
