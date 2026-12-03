import AppKit
import RiverCore
import RiverHelperKit
import RiverMacKit
import SwiftUI

@MainActor @Observable
final class SettingsRequest {
    private(set) var opens = 0
    private var isPending = false

    func open() {
        isPending = true
        opens += 1
    }

    func consume() -> Bool {
        guard isPending else { return false }
        isPending = false
        return true
    }
}

struct SettingsView: View {
    var close: (() -> Void)?
    @Environment(ShortcutStore.self) private var shortcuts
    @AppStorage(PreferenceKey.appearance) private var appearance = Appearance.system
    @State private var permissions = Permissions()

    var body: some View {
        VStack(spacing: 0) {
            if let close {
                SheetHeader(title: "Settings", close: close, isEscapeOn: !shortcuts.isRecording)
            }
            rows
        }
        .frame(width: 520)
        .background(Palette.raised)
        .background(EscapeKey(isEnabled: close != nil && !shortcuts.isRecording) { close?() })
        .onDisappear {
            shortcuts.recording = nil
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow("Appearance", "Light, dark, or match macOS.", symbol: "circle.lefthalf.filled", tint: .indigo) {
                Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                    .frame(width: 204)
            }
            SettingsDivider()
            SettingsRow("Search in Notch", "Global shortcut to open search in the notch.", symbol: "magnifyingglass", tint: .purple) {
                ShortcutRecorder(shortcuts: shortcuts, target: .open)
            }
            SettingsDivider()
            SettingsRow("New Note in Notch", "Global shortcut to start a note in the notch.", symbol: "square.and.pencil", tint: .green) {
                ShortcutRecorder(shortcuts: shortcuts, target: .newNote)
            }
            SettingsDivider()
            SettingsRow("Accessibility", "Reads the text of the window you capture.", symbol: "text.alignleft", tint: .blue) {
                status(for: .accessibility)
            }
            SettingsDivider()
            SettingsRow("Screen Recording", "Takes a picture of the window you capture.", symbol: "camera.viewfinder", tint: .orange) {
                status(for: .screenRecording)
            }
            if needsReopening {
                HStack(spacing: 16) {
                    Text("Already allowed? macOS applies it after River reopens.")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                    Spacer()
                    Button("Reopen River", systemImage: "arrow.clockwise", action: relaunch)
                        .buttonStyle(.raised)
                }
                .padding(.top, 22)
            }
        }
        .padding(EdgeInsets(top: close == nil ? 24 : 10, leading: 24, bottom: 24, trailing: 24))
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: appearance) { appearance.apply() }
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var needsReopening: Bool {
        Permissions.Kind.allCases.contains { permissions.requested.contains($0) && !permissions.isGranted($0) }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Chip(text: "Allowed", symbol: "checkmark")
        } else {
            Button("Allow") { permissions.request(kind) }.buttonStyle(.raised)
        }
    }
}

private struct ShortcutRecorder: View {
    let shortcuts: ShortcutStore
    let target: ShortcutStore.Target
    @State private var monitor = ShortcutMonitor()

    private var current: HotKey {
        switch target {
        case .open: shortcuts.open
        case .newNote: shortcuts.newNote
        }
    }

    private var defaultKey: HotKey {
        switch target {
        case .open: .defaultOpen
        case .newNote: .defaultNewNote
        }
    }

    private var isRecordingThis: Bool {
        shortcuts.recording == target
    }

    var body: some View {
        HStack(spacing: 6) {
            if current != defaultKey && !isRecordingThis {
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    switch target {
                    case .open: shortcuts.resetOpen()
                    case .newNote: shortcuts.resetNewNote()
                    }
                }
                .buttonStyle(.icon(isFilled: false))
                .help("Reset to \(defaultKey.label)")
            }
            if isRecordingThis {
                Text("Press shortcut…")
                    .font(Control.strong)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minWidth: 92)
                    .frame(height: Control.height)
                    .background {
                        Control.shape
                            .fill(Palette.chip)
                            .overlay(Control.shape.strokeBorder(Palette.ink.opacity(0.35)))
                    }
                    .help("Press a shortcut, or Esc to cancel")
            } else {
                Button(action: start) {
                    Text(current.label)
                        .font(Control.strong)
                        .foregroundStyle(Palette.body)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(minWidth: 92)
                        .frame(height: Control.height)
                        .background {
                            Control.shape
                                .fill(Palette.raised)
                                .shadow(color: Palette.lift, radius: 3, y: 1)
                                .overlay(Control.shape.strokeBorder(Palette.edge))
                        }
                        .contentShape(Control.shape)
                }
                .buttonStyle(.plain)
                .help("Click to change shortcut")
            }
        }
        .onChange(of: shortcuts.recording) { _, next in
            if next != target {
                monitor.stop()
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        shortcuts.recording = target
        monitor.start(
            onKey: { key in
                switch target {
                case .open: shortcuts.updateOpen(key)
                case .newNote: shortcuts.updateNewNote(key)
                }
                stop()
            },
            onCancel: {
                stop()
            }
        )
    }

    private func stop() {
        monitor.stop()
        if shortcuts.recording == target {
            shortcuts.recording = nil
        }
    }
}

@MainActor
private final class ShortcutMonitor {
    private var keyMonitor: Any?
    private var clickMonitor: Any?

    func start(onKey: @escaping @MainActor (HotKey) -> Void, onCancel: @escaping @MainActor () -> Void) {
        stop()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { () -> Bool in
                if event.keyCode == 53 {
                    onCancel()
                    return true
                }
                let modifiers = HotKey.Modifiers(eventFlags: event.modifierFlags)
                let candidate = HotKey(keyCode: UInt32(event.keyCode), modifiers: modifiers)
                if candidate.isValid {
                    onKey(candidate)
                    return true
                }
                NSSound.beep()
                return true
            }
            return handled ? nil : event
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                onCancel()
            }
            return event
        }
    }

    func stop() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        keyMonitor = nil
        clickMonitor = nil
    }
}
