#if os(macOS)
import ApplicationServices
import Foundation

public struct CaughtText: Sendable {
    public enum Method: String, Sendable {
        case walk, recognition, chrome, none
    }

    public enum Outcome: String, Sendable {
        case read, notTrusted, noWindow, noPage
    }

    public let text: String
    public let url: URL?
    public let method: Method
    public let outcome: Outcome
    public let matchedWindow: Bool
    public let cutShort: Bool
    public let search: String
    public let page: CaughtPage?

    public init(
        text: String, url: URL?, method: Method, outcome: Outcome = .read, matchedWindow: Bool = true,
        cutShort: Bool = false, search: String = "", page: CaughtPage? = nil
    ) {
        self.text = text
        self.url = url
        self.method = method
        self.outcome = outcome
        self.matchedWindow = matchedWindow
        self.cutShort = cutShort
        self.search = search
        self.page = page
    }

    public func missedPage(of target: CatchTarget) -> Bool {
        outcome == .noPage && WindowText.kind(of: target) == .chromium
    }

    static func missing(_ outcome: Outcome, matchedWindow: Bool = false, search: String = "") -> CaughtText {
        CaughtText(text: "", url: nil, method: .none, outcome: outcome, matchedWindow: matchedWindow, search: search)
    }
}

public actor WindowText {
    enum Kind {
        case chromium, electron, other
    }

    static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "company.thebrowser.Browser", "company.thebrowser.dia", "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    private let queue = DispatchSerialQueue(label: "app.river.window-text")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var prepared: [pid_t: Date?] = [:]

    public init() {}

    public func read(_ target: CatchTarget) -> CaughtText {
        guard AXIsProcessTrusted() else { return .missing(.notTrusted) }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        let app = AXUIElementCreateApplication(target.pid)
        let kind = Self.kind(of: target)
        let firstTime = kind != .other && prepared[target.pid] != target.launchDate
        if firstTime {
            switchOn(app, kind: kind)
        }
        guard let (window, matched) = window(of: app, matching: target.frame) else { return .missing(.noWindow) }

        let content: AXUIElement
        if kind == .other {
            content = webArea(in: window).found ?? window
        } else {
            let wait: Duration = firstTime ? .milliseconds(400) : .milliseconds(60)
            let search = webArea(in: window, until: .now + wait)
            guard let page = search.found else {
                return .missing(
                    .noPage, matchedWindow: matched,
                    search: "looked at \(search.elements) elements in \(search.tries) tries, \(firstTime ? "first read of this app" : "app read before")"
                )
            }
            prepared[target.pid] = target.launchDate
            content = page
        }
        let url = content.url

        var budget = Budget(nodes: 10_000, deadline: .now + .milliseconds(350))
        let tree = walk(content, budget: &budget)
        let page = kind == .chromium
            ? CaughtPage(root: tree, view: tree.frame ?? target.frame, title: content.string(kAXTitleAttribute) ?? target.title, url: url)
            : nil
        return CaughtText(
            text: PageText.text(from: tree), url: url, method: .walk, matchedWindow: matched, cutShort: budget.exhausted, page: page
        )
    }

    private func switchOn(_ app: AXUIElement, kind: Kind) {
        switch kind {
        case .chromium:
            _ = app.string(kAXRoleAttribute)
        case .electron:
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        case .other:
            break
        }
    }

    private func window(of app: AXUIElement, matching frame: CGRect) -> (AXUIElement, matched: Bool)? {
        let windows = app.elements(kAXWindowsAttribute)
        if let match = windows.min(by: { distance($0.frame, frame) < distance($1.frame, frame) }),
           distance(match.frame, frame) < 40 {
            return (match, true)
        }
        return (app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute)).map { ($0, false) }
    }

    private func distance(_ a: CGRect?, _ b: CGRect) -> CGFloat {
        guard let a else { return .greatestFiniteMagnitude }
        return abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    private func webArea(
        in window: AXUIElement, until deadline: ContinuousClock.Instant? = nil
    ) -> (found: AXUIElement?, tries: Int, elements: Int) {
        var tries = 0
        repeat {
            tries += 1
            let search = findWebArea(in: window)
            if search.found != nil { return (search.found, tries, search.elements) }
            guard let deadline, .now < deadline else { return (nil, tries, search.elements) }
            Thread.sleep(forTimeInterval: 0.02)
        } while true
    }

    private func findWebArea(in window: AXUIElement) -> (found: AXUIElement?, elements: Int) {
        var queue = [window]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let element = queue.removeFirst()
            visited += 1
            if element.string(kAXRoleAttribute) == "AXWebArea" {
                return (element, visited)
            }
            queue.append(contentsOf: element.elements(kAXChildrenAttribute))
        }
        return (nil, visited)
    }

    private func walk(_ element: AXUIElement, budget: inout Budget) -> PageNode {
        budget.spend()
        let values = element.values([
            kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
            kAXChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute,
        ])
        let role = values[0] as? String ?? ""
        let text = [values[2], values[3], values[4]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
        let subrole = values[1] as? String
        var children: [PageNode] = []
        if !PageText.isSkipped(role: role, subrole: subrole) {
            for child in values[5] as? [AXUIElement] ?? [] {
                guard !budget.exhausted else { break }
                children.append(walk(child, budget: &budget))
            }
        }
        return PageNode(role: role, subrole: subrole, text: text, frame: Self.frame(position: values[6], size: values[7]), children: children)
    }

    static func frame(position: Any?, size: Any?) -> CGRect? {
        guard let position, let size else { return nil }
        let (place, measure) = (position as CFTypeRef, size as CFTypeRef)
        guard CFGetTypeID(place) == AXValueGetTypeID(), CFGetTypeID(measure) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(place as! AXValue, .cgPoint, &origin), AXValueGetValue(measure as! AXValue, .cgSize, &extent) else {
            return nil
        }
        return CGRect(origin: origin, size: extent)
    }

    static func kind(of target: CatchTarget) -> Kind {
        if let id = target.bundleID, chromiumBundleIDs.contains(id) {
            return .chromium
        }
        if let url = target.bundleURL,
           FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path) {
            return .electron
        }
        return .other
    }
}

struct Budget {
    var nodes: Int
    let deadline: ContinuousClock.Instant

    var exhausted: Bool { nodes <= 0 || ContinuousClock.now >= deadline }

    mutating func spend() {
        nodes -= 1
    }
}

extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ attribute: String) -> String? {
        value(attribute) as? String
    }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func elements(_ attribute: String) -> [AXUIElement] {
        value(attribute) as? [AXUIElement] ?? []
    }

    func values(_ attributes: [String]) -> [Any?] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, attributes as CFArray, AXCopyMultipleAttributeOptions(), &result) == .success,
              let list = result as? [Any], list.count == attributes.count
        else { return Array(repeating: nil, count: attributes.count) }
        return list
    }

    var frame: CGRect? {
        WindowText.frame(position: value(kAXPositionAttribute), size: value(kAXSizeAttribute))
    }

    var url: URL? {
        switch value(kAXURLAttribute) {
        case let url as URL: url
        case let string as String: URL(string: string)
        default: nil
        }
    }
}
#endif
