import Foundation

public struct PageNode: Sendable, Equatable {
    public var role: String
    public var subrole: String?
    public var text: String?
    public var children: [PageNode]

    public init(role: String, subrole: String? = nil, text: String? = nil, children: [PageNode] = []) {
        self.role = role
        self.subrole = subrole
        self.text = text
        self.children = children
    }
}

public enum PageText {
    static let skippedRoles: Set<String> = [
        "AXImage", "AXScrollBar", "AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem", "AXToolbar",
        "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSlider",
        "AXSecureTextField", "AXSplitter", "AXGrowArea", "AXBusyIndicator", "AXProgressIndicator",
    ]
    static let skippedLandmarks: Set<String> = [
        "AXLandmarkNavigation", "AXLandmarkBanner", "AXLandmarkComplementary", "AXLandmarkContentInfo",
        "AXLandmarkSearch",
    ]
    static let inlineRoles: Set<String> = ["AXStaticText"]
    static let lineRoles: Set<String> = ["AXHeading", "AXTextArea", "AXTextField", "AXComboBox"]

    public static func text(from root: PageNode) -> String {
        var writer = Writer()
        writer.add(root)
        return writer.finish()
    }

    public static func clean(_ raw: String) -> String {
        var writer = Writer()
        for line in raw.replacingOccurrences(of: "\u{FFFC}", with: "\n").components(separatedBy: .newlines) {
            writer.line(line)
        }
        return writer.finish()
    }

    private struct Writer {
        private var lines: [String] = []
        private var current = ""

        mutating func add(_ node: PageNode) {
            if skippedRoles.contains(node.role) { return }
            if let subrole = node.subrole, skippedLandmarks.contains(subrole) { return }
            let text = node.text.map(normalize) ?? ""
            if inlineRoles.contains(node.role), !text.isEmpty {
                current = current.isEmpty ? text : current + " " + text
                return
            }
            if lineRoles.contains(node.role), !text.isEmpty {
                line(text)
                return
            }
            flush()
            for child in node.children {
                add(child)
            }
            flush()
        }

        mutating func line(_ text: String) {
            flush()
            current = normalize(text)
            flush()
        }

        mutating func finish() -> String {
            flush()
            return lines.joined(separator: "\n")
        }

        private mutating func flush() {
            let text = normalize(current)
            current = ""
            guard !text.isEmpty, text != lines.last else { return }
            lines.append(text)
        }

        private func normalize(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{FFFC}", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
        }
    }
}
