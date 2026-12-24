import SwiftUI

struct HaruPose {
    /// Distance below the resting place, in points.
    var y = 0.0
    /// 1 is the normal height. Haru gets wider when squashed and thinner when stretched.
    var height = 1.0
    /// How far the sprout leans, in degrees.
    var lean = 0.0
    /// 1 is open and 0 is closed.
    var eyes = 1.0
    /// 1 is open and 0 is closed, which hides it.
    var mouth = 0.0
    var opacity = 1.0
    /// How much of the name is written, from 0 to 1.
    var name = 1.0

    static let beforeHop = HaruPose(y: 90, height: 0.94, opacity: 0, name: 0)
}

/// The character of the app: a small block with a sprout, drawn on a grid of 12 by 10 pixels.
struct Haru: View {
    private static let bodyColor = Color(red: 0.95, green: 0.79, blue: 0.41)
    private static let leafColor = Color(red: 0.37, green: 0.68, blue: 0.34)
    private static let eyeColor = Color(red: 0.17, green: 0.14, blue: 0.13)

    let pose: HaruPose
    /// Size of one pixel of the drawing, in points.
    var pixel: CGFloat = 14

    var body: some View {
        ZStack {
            // The sprout bends where it meets the body.
            Pixels(cells: [CGRect(x: 3, y: 0, width: 2, height: 1), CGRect(x: 6, y: 0, width: 2, height: 1),
                           CGRect(x: 4, y: 1, width: 3, height: 1), CGRect(x: 5, y: 2, width: 1, height: 1.2)])
                .fill(Self.leafColor)
                .rotationEffect(.degrees(pose.lean), anchor: UnitPoint(x: 5.5 / 12, y: 0.3))
            Pixels(cells: [CGRect(x: 1, y: 3, width: 10, height: 6),
                           CGRect(x: 3, y: 8.9, width: 1, height: 1.1), CGRect(x: 8, y: 8.9, width: 1, height: 1.1)])
                .fill(Self.bodyColor)
            Pixels(cells: [CGRect(x: 3, y: 5, width: 1, height: 2), CGRect(x: 8, y: 5, width: 1, height: 2)])
                .fill(Self.eyeColor)
                .scaleEffect(y: pose.eyes, anchor: UnitPoint(x: 0.5, y: 0.6))
            Pixels(cells: [CGRect(x: 5, y: 7, width: 2, height: 1.2)])
                .fill(Self.eyeColor)
                .scaleEffect(y: pose.mouth, anchor: UnitPoint(x: 0.5, y: 0.7))
        }
        .frame(width: 12 * pixel, height: 10 * pixel)
        .scaleEffect(x: 2 - pose.height, y: pose.height, anchor: .bottom)
    }
}

/// Rectangles given in pixels of the 12 by 10 grid.
private struct Pixels: Shape {
    let cells: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRects(cells, transform: CGAffineTransform(scaleX: rect.width / 12, y: rect.height / 10))
        return path
    }
}

/// Haru next to its words in the chat.
struct ChatHaru: View {
    enum Mood {
        case idle, thinking, talking
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let mood: Mood

    var body: some View {
        Group {
            switch reduceMotion ? Mood.idle : mood {
            case .idle:
                haru(HaruPose())
            case .thinking:
                thinking
            case .talking:
                talking
            }
        }
        .transition(.identity)
        .accessibilityHidden(true)
    }

    private func haru(_ pose: HaruPose) -> some View {
        Haru(pose: pose, pixel: 3)
    }

    private var thinking: some View {
        KeyframeAnimator(initialValue: HaruPose(), repeating: true) { pose in
            haru(pose)
        } keyframes: { _ in
            KeyframeTrack(\.lean) {
                CubicKeyframe(12, duration: 0.5)
                CubicKeyframe(-12, duration: 0.9)
                CubicKeyframe(0, duration: 0.5)
            }
            KeyframeTrack(\.eyes) {
                LinearKeyframe(1, duration: 1.2)
                CubicKeyframe(0.15, duration: 0.11)
                CubicKeyframe(1, duration: 0.17)
            }
        }
    }

    private var talking: some View {
        KeyframeAnimator(initialValue: HaruPose(), repeating: true) { pose in
            haru(pose)
        } keyframes: { _ in
            KeyframeTrack(\.mouth) {
                CubicKeyframe(1, duration: 0.11)
                CubicKeyframe(0.2, duration: 0.11)
                CubicKeyframe(0.8, duration: 0.11)
                CubicKeyframe(0, duration: 0.15)
            }
            KeyframeTrack(\.height) {
                CubicKeyframe(1.05, duration: 0.22)
                CubicKeyframe(1, duration: 0.26)
            }
            KeyframeTrack(\.lean) {
                CubicKeyframe(6, duration: 0.14)
                CubicKeyframe(-6, duration: 0.2)
                CubicKeyframe(0, duration: 0.14)
            }
        }
    }
}
