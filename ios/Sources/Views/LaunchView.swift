import SwiftUI

/// Haru jumps in and blinks while the app loads behind it. A tap skips it.
struct LaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let finish: () -> Void

    @State private var pose = HaruFrame(y: 40, showsName: false)

    var body: some View {
        ZStack {
            Color.ground
                .ignoresSafeArea()
            VStack(spacing: 20) {
                Haru(pose: pose)
                Text("하루")
                    .font(.title.bold())
                    .opacity(pose.showsName ? 1 : 0)
            }
        }
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityHidden(true)
        .task {
            let frames = reduceMotion ? [HaruFrame(seconds: 0.8)] : HaruFrame.jump
            do {
                for next in frames {
                    pose = next
                    try await Task.sleep(for: .seconds(next.seconds))
                }
                finish()
            } catch {
                // Skipped with a tap.
            }
        }
    }
}

/// One drawing of Haru. Frames follow each other without anything in between, as in old games.
struct HaruFrame {
    /// Distance below the resting place, in pixels of the drawing.
    var y = 0
    var isSquashed = false
    var isBlinking = false
    /// How far the leaves lean, in pixels of the drawing.
    var lean = 0
    var showsName = true
    var seconds = 0.045

    static let jump: [HaruFrame] =
        [40, 28, 17, 8, 1, -3, -4, -3].map { HaruFrame(y: $0, showsName: false) } + [
            HaruFrame(isSquashed: true, showsName: false, seconds: 0.1),
            HaruFrame(lean: -1, seconds: 0.11),
            HaruFrame(lean: 1, seconds: 0.11),
            HaruFrame(lean: -1, seconds: 0.11),
            HaruFrame(seconds: 0.35),
            HaruFrame(isBlinking: true, seconds: 0.11),
            HaruFrame(seconds: 0.14),
            HaruFrame(y: -1, seconds: 0.09),
            HaruFrame(seconds: 0.3),
        ]
}

/// The character of the app: a small block with a sprout, drawn on a grid of 12 by 10 pixels.
struct Haru: View {
    private static let pixel: CGFloat = 14
    private static let bodyColor = Color(red: 0.95, green: 0.79, blue: 0.41)
    private static let leafColor = Color(red: 0.37, green: 0.68, blue: 0.34)
    private static let eyeColor = Color(red: 0.17, green: 0.14, blue: 0.13)

    let pose: HaruFrame

    var body: some View {
        Canvas { context, _ in
            func fill(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ color: Color) {
                let rect = CGRect(x: x, y: y, width: width, height: height)
                    .applying(CGAffineTransform(scaleX: Self.pixel, y: Self.pixel))
                context.fill(Path(rect), with: .color(color), style: FillStyle(antialiased: false))
            }

            // When squashed, everything above the legs is one pixel lower and the body is wider.
            let top = pose.isSquashed ? 1 : 0
            fill(3 + pose.lean, top, 2, 1, Self.leafColor)
            fill(6 + pose.lean, top, 2, 1, Self.leafColor)
            fill(4 + pose.lean, top + 1, 3, 1, Self.leafColor)
            fill(5, top + 2, 1, 1, Self.leafColor)
            if pose.isSquashed {
                fill(0, 4, 12, 5, Self.bodyColor)
            } else {
                fill(1, 3, 10, 6, Self.bodyColor)
            }
            for x in [3, 8] {
                fill(x, 9, 1, 1, Self.bodyColor)
                if pose.isBlinking {
                    fill(x, 6, 1, 1, Self.eyeColor)
                } else {
                    fill(x, top + 5, 1, 2, Self.eyeColor)
                }
            }
        }
        .frame(width: 12 * Self.pixel, height: 10 * Self.pixel)
        .offset(y: CGFloat(pose.y) * Self.pixel)
    }
}
