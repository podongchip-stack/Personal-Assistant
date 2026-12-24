import SwiftUI

/// Starts, shows and saves a measured walk or run. Closing it does not stop the measurement.
struct WorkoutView: View {
    private static let weightKey = "workoutWeightKg"

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var activity = WorkoutActivity.walk
    @State private var weight = (UserDefaults.standard.object(forKey: WorkoutView.weightKey) as? Double)?.short ?? ""
    @State private var asksToDiscard = false
    @State private var savedCount = 0
    @FocusState private var isWeightFocused: Bool

    private var tracker: WorkoutTracker { app.workout }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rule(weight: 2)
                .padding(.top, 8)
            if let workout = tracker.workout {
                measured(workout)
            } else {
                form
            }
        }
        .padding(.horizontal, 24)
        .background(Color.ground)
        .tint(Color.primary)
        .sensoryFeedback(.success, trigger: savedCount)
        .sensoryFeedback(.impact, trigger: tracker.workout?.resumedAt)
        .confirmationDialog("이 운동을 버릴까요?", isPresented: $asksToDiscard, titleVisibility: .visible) {
            Button("버리기", role: .destructive) {
                tracker.discard()
                dismiss()
            }
        } message: {
            Text("측정한 거리와 경로가 지워져요.")
        }
        .task { await loadWeight() }
    }

    private var header: some View {
        ZStack {
            Text(tracker.workout?.activity.title ?? "운동")
                .font(.headline)
            HStack {
                Button("닫기") { dismiss() }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                Spacer()
            }
        }
    }

    // MARK: Before the start

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            UnderlinePicker(values: WorkoutActivity.allCases, selection: $activity, title: \.title)
                .padding(.vertical, 6)
            Rule(color: .hairline)
            Text("몸무게")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 24)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", text: $weight)
                    .font(.system(size: 36, weight: .bold))
                    .keyboardType(.decimalPad)
                    .focused($isWeightFocused)
                    .accessibilityLabel("몸무게")
                Text("kg")
                    .font(.title3)
            }
            .frame(minHeight: 66)
            Rule()
            Text("칼로리를 어림하는 데만 써요. 거리는 GPS로 재기 때문에 야외에서 정확해요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 12)
            Spacer()
            problem
            primaryButton("시작", action: start)
                .disabled(weightKg == nil)
                .padding(.bottom, 12)
        }
        .contentShape(.rect)
        .onTapGesture { isWeightFocused = false }
    }

    private var weightKg: Double? {
        guard let value = Double(weight.replacingOccurrences(of: ",", with: ".")), (20...400).contains(value) else {
            return nil
        }
        return value
    }

    private func start() {
        guard let weightKg else { return }
        isWeightFocused = false
        UserDefaults.standard.set(weightKg, forKey: Self.weightKey)
        withAnimation(Motion.unfold) { tracker.start(activity, weightKg: weightKg) }
    }

    /// Uses the newest saved weight. Without a connection, the one used last time stays.
    private func loadWeight() async {
        guard tracker.workout == nil, let api = app.api else { return }
        let logs = try? await api.healthLogs(from: Day.today.adding(days: -365), to: .today, kind: .weight)
        if let latest = logs?.last?.weightKg, !isWeightFocused {
            weight = latest.short
        }
    }

    // MARK: Measuring and result

    private func measured(_ workout: Workout) -> some View {
        let isRunning = workout.resumedAt != nil
        return VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                numbers(workout, at: context.date)
            }
            RouteMap(route: workout.route, isLive: !workout.isFinished)
                // The camera is chosen once, so the result needs a map of its own.
                .id(workout.isFinished)
                .padding(.top, 16)
            if isRunning, workout.route.last?.isEmpty == true, tracker.problem == nil {
                Text("GPS 신호를 찾는 중")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
            problem
                .padding(.top, 12)
            HStack(spacing: 12) {
                if workout.isFinished {
                    secondaryButton("버리기") { asksToDiscard = true }
                    primaryButton(tracker.isSaving ? "저장하는 중" : "저장", action: save)
                } else {
                    secondaryButton("끝내기") {
                        withAnimation(Motion.unfold) { tracker.finish() }
                    }
                    primaryButton(isRunning ? "일시정지" : "계속하기") {
                        withAnimation(Motion.unfold) { isRunning ? tracker.pause() : tracker.resume() }
                    }
                }
            }
            .disabled(tracker.isSaving)
            .padding(.vertical, 12)
        }
    }

    private func numbers(_ workout: Workout, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(workout.meters / 1000, format: .number.precision(.fractionLength(2)))
                    .font(.system(size: 72, weight: .bold))
                    .tracking(-3)
                Text("km")
                    .font(.title3)
            }
            HStack(alignment: .top) {
                number("시간", Self.clock(workout.seconds(at: date)))
                number("평균 페이스", workout.pace(at: date).map { "\(Self.clock($0)) /km" } ?? "–")
                number("칼로리", "약 \(Int(workout.calories(at: date))) kcal")
            }
        }
        .monospacedDigit()
        .padding(.top, 12)
    }

    private func number(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        guard let api = app.api else { return }
        Task {
            guard await tracker.save(to: api) else { return }
            savedCount += 1
            app.entriesChanged()
            dismiss()
        }
    }

    // MARK: Parts

    @ViewBuilder
    private var problem: some View {
        if let problem = tracker.problem {
            Text(problem)
                .font(.subheadline)
                .foregroundStyle(Color.sunday)
                .padding(.bottom, 8)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.secondary, lineWidth: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// 5:07 or 1:05:07
    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
