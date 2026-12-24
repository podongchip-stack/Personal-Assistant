import Charts
import SwiftUI

struct HealthView: View {
    private struct Weight: Identifiable, Equatable {
        let id: Int
        let day: Day
        let kg: Double
    }

    private struct MonthData {
        var month: Day
        var weights: [Weight]
        var summary: HealthSummary
    }

    private struct WeekData {
        var sleepLogs: [HealthLog]
        var sleep: HealthSummary
        var lastSleep: HealthSummary
        var exercise: HealthSummary
        var stepDays: [DailySteps]
        var steps: HealthSummary
    }

    private struct LoadKey: Hashable {
        let month: Day
        let revision: Int
    }

    @Environment(AppModel.self) private var app

    @State private var month = Day.today.firstOfMonth
    @State private var monthData: MonthData?
    @State private var weekData: WeekData?
    @State private var touchedDate: Date?
    @State private var errorMessage: String?
    @State private var showsWorkout = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                Rule(weight: 2)
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Color.sunday)
                        .padding(.top, 14)
                }
                weightSection
                    .padding(.top, 14)
                if let weekData {
                    sleepSection(weekData)
                }
                exerciseSection(weekData)
                if let weekData {
                    stepsSection(weekData)
                }
                Button("서버 연결 바꾸기", action: app.disconnect)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .padding(.top, 24)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .refreshable { await app.syncSteps() }
        .task(id: LoadKey(month: month, revision: app.revision)) { await load() }
        .fullScreenCover(isPresented: $showsWorkout) { WorkoutView() }
    }

    private var header: some View {
        HStack {
            Text("건강")
                .font(.title.bold())
            Spacer()
            Menu {
                Picker("월", selection: $month.animation(Motion.settle)) {
                    ForEach(0..<12, id: \.self) { offset in
                        let option = Day.today.firstOfMonth.adding(months: -offset)
                        Text(verbatim: "\(option.year)년 \(option.month)월").tag(option)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: "\(month.month)월")
                        .contentTransition(.numericText(value: Double(month.month)))
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: Weight

    private var weights: [Weight] { monthData?.weights ?? [] }

    /// The day under the finger, or the latest one.
    private var shownWeight: Weight? {
        guard let touchedDate else { return weights.last }
        return weights.min {
            abs($0.day.start.timeIntervalSince(touchedDate)) < abs($1.day.start.timeIntervalSince(touchedDate))
        }
    }

    @ViewBuilder
    private var weightSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("몸무게")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let shownWeight {
                HStack(alignment: .lastTextBaseline) {
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text(shownWeight.kg, format: .number.precision(.fractionLength(1)))
                            .font(.system(size: 54, weight: .bold))
                            .tracking(-2.5)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: shownWeight.kg))
                        Text("kg")
                            .font(.title3)
                    }
                    Spacer()
                    weightDetail(shownWeight)
                }
                .animation(Motion.slide, value: shownWeight)
                weightChart(shownWeight, in: monthData?.month ?? month)
                    .padding(.top, 8)
            } else if monthData != nil {
                Text("이 달에는 기록이 없어요.")
                    .frame(minHeight: 46)
            }
        }
        .sensoryFeedback(.selection, trigger: touchedDate == nil ? nil : shownWeight?.id)
    }

    @ViewBuilder
    private func weightDetail(_ shown: Weight) -> some View {
        Group {
            if touchedDate != nil {
                Text(verbatim: "\(shown.day.month)월 \(shown.day.number)일 \(shown.day.weekdayName)")
            } else if let stats = monthData?.summary.metrics["weight_kg"],
                      let average = stats.avg, let low = stats.min, let high = stats.max {
                Text("평균 \(average.short)\n최저 \(low.short), 최고 \(high.short)")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }

    /// `month` is the month of the loaded data, which stays on screen until the newly chosen one arrives.
    private func weightChart(_ shown: Weight, in month: Day) -> some View {
        let values = weights.map(\.kg)
        let low = (values.min() ?? 0) - 0.5
        let high = (values.max() ?? 0) + 0.5
        return Chart {
            ForEach(weights) { weight in
                LineMark(x: .value("날짜", weight.day.start), y: .value("몸무게", weight.kg))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.primary)
            }
            PointMark(x: .value("날짜", shown.day.start), y: .value("몸무게", shown.kg))
                .symbolSize(80)
                .foregroundStyle(Color.sunday)
        }
        .chartXScale(domain: month.start...month.adding(months: 1).adding(days: -1).start)
        .chartYScale(domain: low...high)
        .chartXSelection(value: $touchedDate)
        .chartXAxis {
            AxisMarks(values: [month.start, shown.day.start]) { value in
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(verbatim: "\(Day(date).number)일")
                            .foregroundStyle(Day(date) == shown.day ? Color.sunday : Color.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .frame(height: 170)
        .animation(Motion.settle, value: weights)
    }

    // MARK: This week

    private func sleepSection(_ week: WeekData) -> some View {
        let thisMonday = Day.today.monday
        let lastMonday = thisMonday.adding(days: -7)
        return section("잠", value: week.sleep.metrics["sleep_hours"]?.avg.map { "평균 \($0.asHours)" }) {
            WeekBars(
                current: hours(week.sleepLogs, from: thisMonday),
                previous: hours(week.sleepLogs, from: lastMonday)
            )
            HStack(spacing: 16) {
                legend("지난주 \(week.lastSleep.metrics["sleep_hours"]?.avg?.asHours ?? "기록 없음")", color: WeekBars.previousColor)
                legend("이번 주", color: .primary)
            }
        }
    }

    /// Also shown before anything is loaded, so that a workout can start without a connection.
    private func exerciseSection(_ week: WeekData?) -> some View {
        section("이번 주 운동", value: week.map { exerciseTotals($0.exercise) } ?? "") {
            Button {
                showsWorkout = true
            } label: {
                Text(workoutButtonTitle)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func exerciseTotals(_ exercise: HealthSummary) -> String? {
        guard exercise.count > 0 else { return nil }
        let totals: [String?] = [
            "\(exercise.count)번",
            exercise.metrics["distance_km"]?.sum.map { "\($0.short) km" },
            exercise.metrics["duration_min"]?.sum.map { ($0 / 60).asHours },
            exercise.metrics["calories_kcal"]?.sum.map { "약 \(Int($0.rounded())) kcal" },
        ]
        return totals.compactMap { $0 }.joined(separator: ", ")
    }

    private var workoutButtonTitle: String {
        guard let workout = app.workout.workout else { return "운동 시작" }
        if workout.isFinished { return "저장하지 않은 운동 보기" }
        return workout.resumedAt == nil ? "멈춘 운동 이어서 하기" : "운동 중, 화면 보기"
    }

    private func stepsSection(_ week: WeekData) -> some View {
        let monday = Day.today.monday
        let average = week.steps.metrics["steps"]?.avg
        return section("걸음", value: average.map { "하루 평균 \(Int($0).formatted())걸음" }) {
            WeekBars(
                current: (0..<7).map { index in
                    Double(week.stepDays.first { $0.date == monday.adding(days: index) }?.steps ?? 0)
                },
                previous: nil
            )
        }
    }

    private func section(_ title: String, value: String?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rule()
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value ?? "기록 없음")
                    .fontWeight(value == nil ? .regular : .semibold)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }
            .padding(.top, 4)
            content()
        }
        .padding(.top, 20)
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(color)
                .frame(width: 10, height: 10)
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func hours(_ logs: [HealthLog], from monday: Day) -> [Double] {
        (0..<7).map { index in
            let day = monday.adding(days: index)
            return logs.filter { $0.date == day }.compactMap(\.sleepHours).reduce(0, +)
        }
    }

    // MARK: Loading

    private func load() async {
        guard let api = app.api else { return }
        let month = month
        let monthEnd = month.adding(months: 1).adding(days: -1)
        let monday = Day.today.monday
        let sunday = monday.adding(days: 6)
        let lastMonday = monday.adding(days: -7)
        do {
            async let weightLogs = api.healthLogs(from: month, to: monthEnd, kind: .weight)
            async let weightSummary = api.summary(of: "weight", from: month, to: monthEnd)
            async let sleepLogs = api.healthLogs(from: lastMonday, to: sunday, kind: .sleep)
            async let sleep = api.summary(of: "sleep", from: monday, to: sunday)
            async let lastSleep = api.summary(of: "sleep", from: lastMonday, to: monday.adding(days: -1))
            async let exercise = api.summary(of: "exercise", from: monday, to: sunday)
            async let stepDays = api.steps(from: monday, to: sunday)
            async let steps = api.summary(of: "steps", from: monday, to: sunday)

            let newMonth = try await MonthData(
                month: month,
                weights: weightLogs.compactMap { log in
                    log.weightKg.map { Weight(id: log.id, day: log.date, kg: $0) }
                },
                summary: weightSummary
            )
            let newWeek = try await WeekData(
                sleepLogs: sleepLogs,
                sleep: sleep,
                lastSleep: lastSleep,
                exercise: exercise,
                stepDays: stepDays,
                steps: steps
            )
            withAnimation(Motion.settle) {
                monthData = newMonth
                weekData = newWeek
                errorMessage = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
        }
    }
}

/// Seven bars from Monday to Sunday, next to those of the week before if given.
private struct WeekBars: View {
    static let previousColor = Color(uiColor: .systemGray4)
    private static let height: CGFloat = 104

    let current: [Double]
    let previous: [Double]?

    private var highest: Double { max((current + (previous ?? [])).max() ?? 0, 1) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                VStack(spacing: 6) {
                    HStack(alignment: .bottom, spacing: 3) {
                        if let previous {
                            bar(previous[index], color: Self.previousColor)
                        }
                        bar(current[index], color: .primary)
                    }
                    .frame(height: Self.height, alignment: .bottom)
                    Text(Day.weekdayNames[index])
                        .font(.footnote)
                        .foregroundStyle(Color.weekday(index))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func bar(_ value: Double, color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: previous == nil ? 20 : 13, height: Self.height * value / highest)
    }
}
