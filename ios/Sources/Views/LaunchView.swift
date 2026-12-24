import SwiftUI

/// Haru hops in softly and blinks while the app loads behind it. A tap skips it.
struct LaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let finish: () -> Void

    @State private var hasAppeared = false

    var body: some View {
        ZStack {
            Color.ground
                .ignoresSafeArea()
            if reduceMotion {
                scene(HaruPose())
            } else {
                hop
            }
        }
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityHidden(true)
        .task {
            hasAppeared = true
            do {
                try await Task.sleep(for: .seconds(reduceMotion ? 0.8 : 2.2))
                finish()
            } catch {
                // Skipped with a tap.
            }
        }
    }

    private var hop: some View {
        KeyframeAnimator(initialValue: HaruPose.beforeHop, trigger: hasAppeared) { pose in
            scene(pose)
        } keyframes: { _ in
            KeyframeTrack(\.opacity) {
                CubicKeyframe(1, duration: 0.35)
            }
            KeyframeTrack(\.y) {
                CubicKeyframe(-22, duration: 0.5)
                CubicKeyframe(0, duration: 0.32)
            }
            KeyframeTrack(\.height) {
                CubicKeyframe(1.04, duration: 0.4)
                CubicKeyframe(1, duration: 0.36)
                CubicKeyframe(0.92, duration: 0.18)
                SpringKeyframe(1, duration: 0.8, spring: .bouncy(duration: 0.6))
            }
            KeyframeTrack(\.lean) {
                CubicKeyframe(-5, duration: 0.5)
                CubicKeyframe(8, duration: 0.42)
                CubicKeyframe(-5, duration: 0.34)
                CubicKeyframe(2.5, duration: 0.34)
                CubicKeyframe(0, duration: 0.36)
            }
            KeyframeTrack(\.eyes) {
                LinearKeyframe(1, duration: 1.35)
                CubicKeyframe(0.15, duration: 0.11)
                CubicKeyframe(1, duration: 0.17)
            }
            KeyframeTrack(\.name) {
                LinearKeyframe(0, duration: 0.7)
                CubicKeyframe(1, duration: 0.8)
            }
        }
    }

    private func scene(_ pose: HaruPose) -> some View {
        VStack(spacing: 20) {
            Haru(pose: pose)
                .offset(y: pose.y)
                .opacity(pose.opacity)
            Image("HaruName")
                .resizable()
                .scaledToFit()
                .frame(width: 118)
                .foregroundStyle(Color.primary)
                .mask {
                    // Uncovers the name from left to right with a soft edge, as if a brush wrote it.
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: UnitPoint(x: pose.name * 1.2 - 0.2, y: 0.5),
                        endPoint: UnitPoint(x: pose.name * 1.2, y: 0.5)
                    )
                }
        }
    }
}
