#if os(macOS)
import AppKit
import RiverDesign
import SwiftUI

public struct SearchTextField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let fontSize: CGFloat
    private let focusToken: Int
    private let onEscape: () -> Void
    private let onStep: ((Int) -> Void)?

    public init(
        text: Binding<String>, placeholder: String, fontSize: CGFloat = 14, focusToken: Int = 0,
        onEscape: @escaping () -> Void, onStep: ((Int) -> Void)? = nil
    ) {
        _text = text
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.focusToken = focusToken
        self.onEscape = onEscape
        self.onStep = onStep
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onEscape: () -> Void
        var onStep: ((Int) -> Void)?
        var lastFocusToken = -1

        init(text: Binding<String>, onEscape: @escaping () -> Void) {
            self.text = text
            self.onEscape = onEscape
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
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

    public final class ContainerView: NSView {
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

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
            if window != nil {
                Task { @MainActor [weak self] in
                    self?.focus()
                }
            }
        }

        public override func viewDidChangeEffectiveAppearance() {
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

    public func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(text: $text, onEscape: onEscape)
        coordinator.onStep = onStep
        return coordinator
    }

    public func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(placeholder: placeholder, fontSize: fontSize)
        view.field.delegate = context.coordinator
        view.field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        return view
    }

    public func updateNSView(_ view: ContainerView, context: Context) {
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
#endif
