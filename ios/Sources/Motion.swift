import SwiftUI

/// Every animation in the app. Change the feel here.
@MainActor
enum Motion {
    /// Underlines, numbers and page changes: quick, with a small bounce.
    static var slide: Animation { reduced ?? .spring(duration: 0.38, bounce: 0.22) }
    /// Entries that unfold and lists that make room for them.
    static var unfold: Animation { reduced ?? .spring(duration: 0.5, bounce: 0.18) }
    /// Chart lines and bars that move to new values.
    static var settle: Animation { reduced ?? .spring(duration: 0.65, bounce: 0.12) }

    static func page(forward: Bool) -> AnyTransition {
        isReduced ? .opacity : .push(from: forward ? .trailing : .leading)
    }

    static var fold: AnyTransition {
        isReduced ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    static var rise: AnyTransition {
        isReduced ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private static var isReduced: Bool { UIAccessibility.isReduceMotionEnabled }
    private static var reduced: Animation? { isReduced ? .easeInOut(duration: 0.15) : nil }
}
