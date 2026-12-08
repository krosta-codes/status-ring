import AppKit
import ApplicationServices
import Foundation

/// A node of the menu bar extras tree, decoupled from Accessibility so the lookup is testable.
final class MenuExtraNode {
    let identifier: String?
    let children: [MenuExtraNode]
    private let pressAction: () -> Bool

    init(identifier: String?, children: [MenuExtraNode] = [], press: @escaping () -> Bool = { false }) {
        self.identifier = identifier
        self.children = children
        self.pressAction = press
    }

    func press() -> Bool { pressAction() }
}

/// Supplies the extras tree of one menu bar host process. Real one reads Accessibility, only when asked.
protocol MenuExtrasTreeProvider {
    func extrasRoot(hostBundleID: String) -> MenuExtraNode?
}

/// "AirPlay…" row: open the macOS Sound menu extra, or Sound Settings without Accessibility trust.
enum AirPlayMenuOpener {
    /// macOS 26+ hosts system menu extras in MenuBarAgent, older systems in ControlCenter.
    static let hostBundleIDs = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]
    static let soundIdentifier = "com.apple.menuextra.sound"
    static let soundSettingsOutputURL = "x-apple.systempreferences:com.apple.Sound-Settings.extension?output"

    enum Outcome: Equatable {
        case pressedSoundMenu
        case openedSoundSettings
    }

    /// Depth-first search of the extras tree for the Sound item.
    static func findSoundItem(in node: MenuExtraNode, depth: Int = 0) -> MenuExtraNode? {
        if node.identifier == soundIdentifier { return node }
        guard depth < 4 else { return nil }
        for child in node.children {
            if let found = findSoundItem(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    static func findSoundItem(provider: MenuExtrasTreeProvider) -> MenuExtraNode? {
        for host in hostBundleIDs {
            if let root = provider.extrasRoot(hostBundleID: host), let item = findSoundItem(in: root) {
                return item
            }
        }
        return nil
    }

    /// Pure routing. `trusted` false skips every Accessibility read.
    @discardableResult
    static func open(trusted: Bool,
                     provider: MenuExtrasTreeProvider,
                     openSoundSettings: () -> Void) -> Outcome {
        if trusted, let item = findSoundItem(provider: provider), item.press() {
            return .pressedSoundMenu
        }
        openSoundSettings()
        return .openedSoundSettings
    }

    /// Row tap. Call after the popover closed. No Accessibility work happens before this.
    static func activate() {
        DispatchQueue.main.async {
            open(trusted: AXIsProcessTrusted(), provider: AXMenuExtrasProvider(), openSoundSettings: openSoundSettingsPane)
        }
    }

    static func openSoundSettingsPane() {
        if let url = URL(string: soundSettingsOutputURL), NSWorkspace.shared.open(url) { return }
        SystemSettingsOpener.open(.sound)
    }

    /// SF Symbol of the row: `airplay.audio` where the system has it, else the older name.
    static var symbolName: String {
        NSImage(systemSymbolName: "airplay.audio", accessibilityDescription: nil) != nil ? "airplay.audio" : "airplayaudio"
    }
}

/// Reads app element -> kAXExtrasMenuBarAttribute -> children into `MenuExtraNode`s.
struct AXMenuExtrasProvider: MenuExtrasTreeProvider {
    func extrasRoot(hostBundleID: String) -> MenuExtraNode? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: hostBundleID).first else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1.0)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXExtrasMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return node(for: value as! AXUIElement, depth: 0)
    }

    private func node(for element: AXUIElement, depth: Int) -> MenuExtraNode {
        var ident: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXIdentifierAttribute as CFString, &ident)
        var kids: CFTypeRef?
        var children: [MenuExtraNode] = []
        if depth < 3,
           AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &kids) == .success,
           let list = kids as? [AXUIElement] {
            children = list.map { node(for: $0, depth: depth + 1) }
        }
        return MenuExtraNode(identifier: ident as? String, children: children) {
            AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
    }
}
