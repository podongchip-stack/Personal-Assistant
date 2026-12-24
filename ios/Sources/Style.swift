import SwiftUI

extension Color {
    static let ground = Color(uiColor: .systemBackground)
    static let bubble = Color(uiColor: .secondarySystemBackground)
    static let hairline = Color(uiColor: .separator)
    /// Sunday, the current time and cancelling.
    static let sunday = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.42, blue: 0.38, alpha: 1)
            : UIColor(red: 0.77, green: 0.15, blue: 0.11, alpha: 1)
    })
    static let saturday = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.48, green: 0.68, blue: 1.0, alpha: 1)
            : UIColor(red: 0.12, green: 0.33, blue: 0.65, alpha: 1)
    })

    static func weekday(_ index: Int) -> Color {
        switch index {
        case 5: .saturday
        case 6: .sunday
        default: .primary
        }
    }
}

struct Rule: View {
    var weight: CGFloat = 1
    var color: Color = .primary

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(height: weight)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Color.ground)
            .background(Color.primary.opacity(isEnabled ? 1 : 0.35), in: .rect(cornerRadius: 10))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.slide, value: configuration.isPressed)
    }
}

/// A row of words with an underline that slides to the selected one.
struct UnderlinePicker<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                Button {
                    withAnimation(Motion.slide) { selection = value }
                } label: {
                    Text(title(value))
                        .fontWeight(value == selection ? .bold : .regular)
                        .foregroundStyle(value == selection ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .bottom) {
                            if value == selection {
                                Rule(weight: 3)
                                    .matchedGeometryEffect(id: "underline", in: namespace)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == selection ? .isSelected : [])
            }
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

extension Double {
    /// At most two decimals: 72.4, 5. Without a thousands separator, so that it can be edited and read back.
    var short: String { formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }

    /// Hours as "7시간 30분"
    var asHours: String {
        let minutes = Int((self * 60).rounded())
        let parts = [
            minutes >= 60 ? "\(minutes / 60)시간" : nil,
            minutes % 60 > 0 || minutes == 0 ? "\(minutes % 60)분" : nil,
        ]
        return parts.compactMap { $0 }.joined(separator: " ")
    }
}
