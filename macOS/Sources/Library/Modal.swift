import AppKit
import SwiftUI

struct CloseButton: View {
    let action: () -> Void
    var isEscapeOn = true

    var body: some View {
        Button("Close", systemImage: "xmark", action: action)
            .buttonStyle(.icon)
            .keyboardShortcut(isEscapeOn ? .cancelAction : nil)
            .help("Close (esc)")
    }
}

struct SheetHeader: View {
    let title: String
    let close: () -> Void
    var isEscapeOn = true

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .kerning(-0.3)
                .lineLimit(1)
            Spacer(minLength: 12)
            CloseButton(action: close, isEscapeOn: isEscapeOn)
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24))
    }
}

struct EscapeKey: NSViewRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    final class Watcher: NSView {
        var isEnabled = true
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated {
                    self?.handle(event) ?? false
                }
                return handled ? nil : event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard isEnabled, event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let window, event.window === window, window.attachedSheet == nil
            else { return false }
            if let input = window.firstResponder as? any NSTextInputClient, input.hasMarkedText() {
                return false
            }
            action()
            return true
        }
    }

    func makeNSView(context: Context) -> Watcher {
        let watcher = Watcher()
        watcher.isEnabled = isEnabled
        watcher.action = action
        return watcher
    }

    func updateNSView(_ watcher: Watcher, context: Context) {
        watcher.isEnabled = isEnabled
        watcher.action = action
    }

    static func dismantleNSView(_ watcher: Watcher, coordinator: ()) {
        watcher.stop()
    }
}

struct OutsideClick: NSViewRepresentable {
    let action: () -> Void

    final class Watcher: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                let outside = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let sheet = self.window, let parent = sheet.sheetParent else { return false }
                    return event.window === parent
                }
                guard outside else { return event }
                MainActor.assumeIsolated { self?.action() }
                return nil
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Watcher {
        let watcher = Watcher()
        watcher.action = action
        return watcher
    }

    func updateNSView(_ watcher: Watcher, context: Context) {
        watcher.action = action
    }

    static func dismantleNSView(_ watcher: Watcher, coordinator: ()) {
        watcher.stop()
    }
}
