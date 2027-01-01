import AppKit
import SwiftUI

/// Timings measured frame by frame from the native Control Center recording.
enum PopoverMotion {
    static func isReduced(reduceMotion: Bool, lowPower: Bool) -> Bool { reduceMotion || lowPower }

    /// Read at each use, so a change in System Settings applies at once.
    static var isReduced: Bool {
        isReduced(
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }

    /// `nil` (no animation) under Reduce Motion and in Low Power Mode.
    static func unlessReduced(_ animation: Animation) -> Animation? { isReduced ? nil : animation }

    static let closeDuration: Double = 0.17
    /// Spring used when a module expands into or retracts from its detail view.
    static var detail: Animation? { unlessReduced(.spring(duration: 0.46, bounce: 0.08)) }
    /// Time to wait for a retract before the popover starts fading.
    static var retractDuration: Double { isReduced ? 0 : 0.42 }
    static var openOpacity: Animation? { unlessReduced(.easeOut(duration: 0.26)) }
    static var openBlur: Animation? { unlessReduced(.easeOut(duration: 0.30).delay(0.02)) }
    static var close: Animation? { unlessReduced(.linear(duration: closeDuration)) }
    /// Popover settling from the menu bar on open.
    static var openSettle: Animation? { unlessReduced(.spring(duration: 0.32, bounce: 0.1)) }
    /// Detail content waits for the surface to grow, then fades in.
    static var detailContentIn: Animation? { unlessReduced(.easeOut(duration: 0.22).delay(0.14)) }
    static var detailContentOut: Animation? { unlessReduced(.easeIn(duration: 0.12)) }
}

/// Drives the blur + fade used when the popover panel opens and closes.
@MainActor
final class PopoverPresentationState: ObservableObject {
    static let shared = PopoverPresentationState()

    @Published private(set) var isShown = false
    @Published private(set) var hiddenBlur: CGFloat = 10
    /// Set by the popover while a module is expanded into its detail view.
    var isDetailOpen = false
    /// Incremented to ask the popover to retract its expanded module.
    @Published private(set) var retractRequest = 0

    /// Call while the panel is still hidden, before it is ordered front.
    func prepareToShow() { hiddenBlur = 10 }

    func show() { isShown = true }

    /// Returns true when a module was expanded and is now retracting.
    func retractDetailIfNeeded() -> Bool {
        guard isDetailOpen else { return false }
        retractRequest += 1
        return true
    }

    func hide() {
        hiddenBlur = 4
        isShown = false
    }
}
