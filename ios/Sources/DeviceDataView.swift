import SwiftUI

/// Shows what the iPhone provides by itself, to check signing, permissions and the sleep estimate on a real device.
struct DeviceDataView: View {
    private let stepReader = StepReader()
    private let sleepEstimator = SleepEstimator()

    @State private var days: [DailySteps] = []
    @State private var nights: [SleepEstimate] = []
    @State private var stepsMessage: String? = "읽는 중이에요."
    @State private var sleepMessage: String? = "읽는 중이에요."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header("걸음", message: stepsMessage)
                ForEach(days.reversed()) { day in
                    row(day.date, detail: nil, value: "\(day.steps.formatted())걸음")
                }
                header("잠 (추정)", message: sleepMessage)
                    .padding(.top, 32)
                ForEach(nights.reversed()) { night in
                    row(
                        night.day,
                        detail: "\(time(night.start)) – \(time(night.end))",
                        value: Duration.seconds(night.duration)
                            .formatted(.units(allowed: [.hours, .minutes], width: .wide))
                    )
                }
            }
            .padding(24)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func header(_ title: String, message: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title.bold())
            Rectangle()
                .frame(height: 2)
            if let message {
                Text(message)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ date: Date, detail: String?, value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text(date, format: .dateTime.month().day().weekday())
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                    }
                }
                .foregroundStyle(.secondary)
                Spacer()
                Text(value)
                    .fontWeight(.semibold)
            }
            .monospacedDigit()
            .padding(.vertical, 12)
            Divider()
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func load() async {
        await loadSteps()
        await loadSleep()
    }

    private func loadSteps() async {
        do {
            try await stepReader.requestAccess()
            days = try await stepReader.recentDays(7)
            stepsMessage = days.isEmpty ? "걸음 수가 없어요. 건강 앱에서 걸음 읽기를 허용했는지 확인해 주세요." : nil
        } catch {
            stepsMessage = "읽지 못했어요: \(error.localizedDescription)"
        }
    }

    private func loadSleep() async {
        do {
            nights = try await sleepEstimator.recentNights(7)
            sleepMessage = nights.isEmpty ? "추정할 만한 기록이 없어요." : nil
        } catch {
            sleepMessage = "읽지 못했어요: \(error.localizedDescription)"
        }
    }
}
