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
    var river: River?
    var close: (() -> Void)?
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(ChromeExtension.self) private var chrome
    @Environment(Updater.self) private var updates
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
            SettingsRow("Capture Window", "Global shortcut to capture the window in front.", symbol: "viewfinder", tint: .red) {
                ShortcutRecorder(shortcuts: shortcuts, target: .capture)
            }
            SettingsDivider()
            SettingsRow("Continue in Notch", "Global shortcut to open the notch where you left it.", symbol: "arrow.uturn.backward", tint: .teal) {
                ShortcutRecorder(shortcuts: shortcuts, target: .notch)
            }
            SettingsDivider()
            SettingsRow("Search in Notch", "Global shortcut to open search in the notch.", symbol: "magnifyingglass", tint: .purple) {
                ShortcutRecorder(shortcuts: shortcuts, target: .search)
            }
            SettingsDivider()
            SettingsRow("New Note in Notch", "Global shortcut to start a note in the notch.", symbol: "square.and.pencil", tint: .green) {
                ShortcutRecorder(shortcuts: shortcuts, target: .note)
            }
            SettingsDivider()
            SettingsRow("Accessibility", "Reads the text of the window you capture.", symbol: "text.alignleft", tint: .blue) {
                status(for: .accessibility)
            }
            SettingsDivider()
            SettingsRow("Screen Recording", "Takes a picture of the window you capture.", symbol: "camera.viewfinder", tint: .orange) {
                status(for: .screenRecording)
            }
            if chrome.hasBrowser {
                SettingsDivider()
                SettingsRow("Chrome Extension", "Reads the pages you capture in Chrome.", symbol: "puzzlepiece.extension", tint: .pink) {
                    if chrome.isConnected {
                        Chip(text: "Connected", symbol: "checkmark")
                    } else {
                        Button("Add to Chrome", action: chrome.add).buttonStyle(.raised)
                    }
                }
            }
            SettingsDivider()
            if let river {
                SettingsRow("iCloud Sync", "Keeps your library in sync across devices.", symbol: "icloud", tint: .blue) {
                    SyncControl(river: river)
                }
                SettingsDivider()
            }
            SettingsRow("Updates", updateDetail, symbol: "arrow.down.circle", tint: .cyan) {
                if updates.availableVersion != nil {
                    Button("Update", action: updates.install).buttonStyle(.raised)
                } else {
                    Button("Check for Updates", action: updates.check)
                        .buttonStyle(.raised)
                        .disabled(!updates.canCheck)
                }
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
                await chrome.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var updateDetail: String {
        if let version = updates.availableVersion {
            "River \(version) is available. You have \(updates.currentVersion)."
        } else {
            "Version \(updates.currentVersion)."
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
    let target: ShortcutAction
    @State private var monitor = ShortcutMonitor()

    private var current: HotKey {
        shortcuts[target]
    }

    private var isRecordingThis: Bool {
        shortcuts.recording == target
    }

    var body: some View {
        HStack(spacing: 6) {
            if current != target.fallback && !isRecordingThis {
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    if !shortcuts.reset(target) {
                        NSSound.beep()
                    }
                }
                .buttonStyle(.icon(isFilled: false))
                .help("Reset to \(target.fallback.label)")
            }
            if isRecordingThis {
                Text(monitor.held.isEmpty ? "Press shortcut…" : monitor.held)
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
                    .help("Press a shortcut, hold and let go of two or more modifier keys, or press Esc to cancel")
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
                if key == current || shortcuts.update(target, to: key) {
                    stop()
                } else {
                    NSSound.beep()
                }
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

@MainActor @Observable
private final class ShortcutMonitor {
    private(set) var held = ""

    @ObservationIgnored private var peak: HotKey.Modifiers = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var clickMonitor: Any?

    func start(onKey: @escaping @MainActor (HotKey) -> Void, onCancel: @escaping @MainActor () -> Void) {
        stop()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let isModifiers = event.type == .flagsChanged
            let keyCode = UInt32(event.keyCode)
            let modifiers = HotKey.Modifiers(eventFlags: event.modifierFlags)
            let handled = MainActor.assumeIsolated { () -> Bool in
                if isModifiers {
                    self?.changed(to: modifiers, onKey: onKey)
                    return false
                }
                self?.peak = []
                if keyCode == 53 {
                    onCancel()
                    return true
                }
                let candidate = HotKey(keyCode: keyCode, modifiers: modifiers)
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
        peak = []
        held = ""
    }

    private func changed(to modifiers: HotKey.Modifiers, onKey: @MainActor (HotKey) -> Void) {
        held = modifiers.symbols
        if !modifiers.isSubset(of: peak) || modifiers == peak {
            peak = modifiers
            return
        }
        let chord = HotKey(modifiers: peak)
        peak = modifiers
        if chord.isValid {
            onKey(chord)
        }
    }
}
