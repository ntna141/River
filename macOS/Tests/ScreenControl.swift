import AppKit

@MainActor struct ScreenControl {
    let node: NSObject

    var label: String {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityHelp"].lazy.map(text).first { !$0.isEmpty } ?? ""
    }

    var value: String { text("accessibilityValue") }

    var isButton: Bool {
        ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXDisclosureTriangle"].contains(text("accessibilityRole"))
    }

    var frame: NSRect {
        guard node.responds(to: NSSelectorFromString("accessibilityFrame")) else { return .null }
        return node.value(forKey: "accessibilityFrame") as? NSRect ?? .null
    }

    private func text(_ name: String) -> String {
        let selector = NSSelectorFromString(name)
        guard node.responds(to: selector) else { return "" }
        return node.perform(selector)?.takeUnretainedValue() as? String ?? ""
    }

    func press() -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard node.responds(to: selector) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(node.method(for: selector), to: Press.self)(node, selector)
    }

    static func enable() {
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        NSApplication.shared.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
    }

    static func all(in window: NSWindow) -> [ScreenControl] {
        guard let root = window.contentView else { return [] }
        var found: [ScreenControl] = []
        var seen: Set<ObjectIdentifier> = []
        var waiting: [NSObject] = [root]
        while let node = waiting.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            found.append(ScreenControl(node: node))
            let selector = NSSelectorFromString("accessibilityChildren")
            if node.responds(to: selector), let children = node.perform(selector)?.takeUnretainedValue() as? [NSObject] {
                waiting += children.reversed()
            }
        }
        return found
    }
}
