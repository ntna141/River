import AppKit
import RiverDesign
import RiverEditor
import RiverLibrary
import RiverUI
import SwiftUI

struct EntryTrail: View {
    let entry: LibraryEntry
    var sources: [SourceLink] = []
    var showsLink = true

    var body: some View {
        HStack(spacing: 8) {
            if let app = entry.app {
                SourceApp(name: app, bundleID: entry.appID, link: entry.link)
            }
            Text(entry.day)
                .padding(.leading, entry.app == nil ? 0 : 2)
            if showsLink {
                if sources.count > 1 {
                    Text("·")
                    SourcesValue(sources: sources, page: entry.link, site: entry.site)
                } else if let link = entry.link, let site = entry.site {
                    Text("·")
                    LinkValue(link: link, site: site)
                }
            }
        }
    }
}

struct SourceApp: View {
    let name: String
    let bundleID: String?
    let link: URL?
    @State private var appURL: URL?
    @State private var icon: NSImage?
    @State private var isHovered = false

    var body: some View {
        Group {
            if let appURL {
                Button {
                    open(in: appURL)
                } label: {
                    SourceAppBadge(name: name, opens: true, isHovered: isHovered, icon: icon.map(Image.init(nsImage:)))
                }
                .buttonStyle(.plain)
                .help(link == nil ? "Open \(name)" : "Open in \(name)")
                .onHover { isHovered = $0 }
            } else {
                SourceAppBadge(name: name, opens: false, isHovered: isHovered, icon: icon.map(Image.init(nsImage:)))
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .task(id: bundleID) {
            appURL = bundleID.flatMap(AppIcons.url(for:))
            icon = bundleID.flatMap(AppIcons.icon(for:))
        }
    }

    private func open(in appURL: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let link {
            NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        }
    }
}

@MainActor
enum AppIcons {
    private static var urls: [String: URL] = [:]
    private static var icons: [String: NSImage] = [:]
    private static var cgIcons: [String: CGImage] = [:]
    private static var inflightCG: [String: Task<CGImage?, Never>] = [:]
    private static var missing: Set<String> = []

    static func url(for bundleID: String) -> URL? {
        if let url = urls[bundleID] {
            return url
        }
        guard !missing.contains(bundleID), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        urls[bundleID] = url
        return url
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let icon = icons[bundleID] {
            return icon
        }
        guard let url = url(for: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    static func cachedCGIcon(for bundleID: String, side: Int = 28) -> CGImage? {
        cgIcons["\(bundleID)-\(side)"]
    }

    static func loadCGIcon(for bundleID: String, side: Int = 28) async -> CGImage? {
        let key = "\(bundleID)-\(side)"
        if let cached = cgIcons[key] {
            return cached
        }
        if missing.contains(bundleID) {
            return nil
        }
        if let task = inflightCG[key] {
            return await task.value
        }
        let task = Task.detached(priority: .utility) { () -> (URL?, CGImage?) in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return (nil, nil)
            }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: bitmapInfo
            ) else { return (url, nil) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            icon.draw(
                in: NSRect(x: 0, y: 0, width: side, height: side),
                from: .zero, operation: .sourceOver, fraction: 1
            )
            NSGraphicsContext.restoreGraphicsState()
            return (url, ctx.makeImage())
        }
        let wrapped = Task<CGImage?, Never> {
            let (url, made) = await task.value
            if let url {
                urls[bundleID] = url
            } else {
                missing.insert(bundleID)
            }
            if let made {
                cgIcons[key] = made
            }
            inflightCG[key] = nil
            return made
        }
        inflightCG[key] = wrapped
        return await wrapped.value
    }
}

struct NoteFindBar: View {
    let controller: MarkdownEditor.Controller
    let text: String
    var isKey = true
    let close: () -> Void
    @State private var query = MarkdownEditor.Controller.FindQuery()
    @State private var current = 0
    @State private var total = 0

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                SearchTextField(
                    text: $query.text, placeholder: "Find in note",
                    onEscape: close, onStep: { find(step: $0) }
                )
                .frame(maxWidth: .infinity)
                HStack(spacing: 2) {
                    option("Aa", help: "Match Case", isOn: $query.matchCase)
                    option("ab", help: "Match Whole Word", isOn: $query.wholeWord, underline: true)
                }
                if !query.text.isEmpty {
                    Text(total == 0 ? "No matches" : "\(current) of \(total)")
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Palette.chip, in: TagPill.shape)
            Group {
                Button("Previous match", systemImage: "chevron.up") { find(step: -1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g", modifiers: [.command, .shift]) : nil)
                    .help("Previous match (⇧⌘G)")
                Button("Next match", systemImage: "chevron.down") { find(step: 1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g") : nil)
                    .help("Next match (⌘G)")
            }
            .disabled(total == 0)
            .opacity(total == 0 ? 0.4 : 1)
            Button("Close Find", systemImage: "xmark", action: close)
                .help("Close Find (esc)")
        }
        .buttonStyle(.icon(isFilled: false, size: 24, font: .system(size: 12, weight: .medium), corner: 5))
        .font(.system(size: 12))
        .foregroundStyle(Palette.gray)
        .padding(.top, 8)
        .onChange(of: query) { find() }
        .onChange(of: text) {
            if !query.text.isEmpty { find(refresh: true) }
        }
    }

    private func option(_ label: String, help: String, isOn: Binding<Bool>, underline: Bool = false) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .underline(underline)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? Palette.ink : Palette.gray)
                .frame(width: 24, height: 20)
                .background(isOn.wrappedValue ? Palette.hover : .clear, in: TagPill.shape)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private func find(step: Int = 0, refresh: Bool = false) {
        controller.find(query, step: step, refresh: refresh) { index, count in
            current = index
            total = count
        }
    }
}

struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 14
    var focusToken = 0
    let onEscape: () -> Void
    var onStep: ((Int) -> Void)?

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onEscape: () -> Void
        var onStep: ((Int) -> Void)?
        var lastFocusToken = -1

        init(text: Binding<String>, onEscape: @escaping () -> Void) {
            self.text = text
            self.onEscape = onEscape
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape()
                return true
            }
            if let onStep, commandSelector == #selector(NSResponder.insertNewline(_:)) ||
                commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
                onStep(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
                return true
            }
            return false
        }
    }

    final class ContainerView: NSView {
        let field = NSTextField()
        private let placeholderText: String

        init(placeholder: String, fontSize: CGFloat) {
            placeholderText = placeholder
            super.init(frame: .zero)
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: fontSize)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setAccessibilityLabel(placeholder)
            addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor),
                field.trailingAnchor.constraint(equalTo: trailingAnchor),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            applyAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
            if window != nil {
                Task { @MainActor [weak self] in
                    self?.focus()
                }
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyAppearance()
        }

        func focus() {
            guard let window, window.canBecomeKey else { return }
            if !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            if window.firstResponder !== field.currentEditor() {
                window.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() as? NSTextView {
                let end = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }

        private func applyAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                field.textColor = Palette.inkColor
                field.placeholderAttributedString = NSAttributedString(
                    string: placeholderText,
                    attributes: [
                        .font: field.font ?? NSFont.systemFont(ofSize: 14),
                        .foregroundColor: Palette.grayColor,
                    ]
                )
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(text: $text, onEscape: onEscape)
        coordinator.onStep = onStep
        return coordinator
    }

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(placeholder: placeholder, fontSize: fontSize)
        view.field.delegate = context.coordinator
        view.field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onEscape = onEscape
        context.coordinator.onStep = onStep
        if view.field.stringValue != text {
            view.field.stringValue = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            Task { @MainActor in
                view.focus()
            }
        }
    }
}
