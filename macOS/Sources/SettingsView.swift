import AppKit
import Carbon.HIToolbox
import RiverDesign
import RiverHelperLink
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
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
    @Environment(CommandLineTool.self) private var commandLine
    @Environment(Updater.self) private var updates
    @Environment(\.importQueue) private var queue
    @State private var imports = ImportList()
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing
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
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(note: river?.searchModelFailure) {
                SettingsRow("Appearance", symbol: "circle.lefthalf.filled") {
                    Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                        .frame(width: 204)
                }
                SettingsRow("Library Beside Notes", symbol: librarySide.sidebarSymbol) {
                    Segments(options: PaneEdge.allCases.map { ($0, $0.title) }, selection: $librarySide)
                        .frame(width: 136)
                }
                .help("The side the library opens on next to a note")
                if let river {
                    SettingsRow("iCloud Sync", symbol: "icloud") {
                        SyncControl(river: river)
                    }
                    .help("Keeps your library in sync across devices")
                    SearchModelsRow(river: river)
                    RecentlyDeletedRow(library: river.library)
                    SettingsRow("Command Line", status: commandLine.failure, symbol: "terminal") {
                        Toggle("Command Line", isOn: Binding(get: { commandLine.isOn }, set: { commandLine.turn(on: $0) }))
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    .help("Lets AI agents search, read, edit and add to your library with the river command")
                }
                SettingsRow("Updates", status: updateStatus, symbol: "arrow.down.circle") {
                    if updates.availableVersion != nil {
                        Button("Update", action: updates.install).buttonStyle(.raised)
                    } else {
                        Button("Check for Updates", action: updates.check)
                            .buttonStyle(.raised)
                            .disabled(!updates.canCheck)
                    }
                }
            }
            if let queue, !imports.jobs.isEmpty {
                ImportRows(imports, queue: queue)
            }
            SettingsGroup("Shortcuts") {
                SettingsRow("Capture Window", symbol: "viewfinder") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .capture)
                }
                .help("Global shortcut to capture the window in front")
                SettingsRow("Capture Region", symbol: "rectangle.dashed") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .region)
                }
                .help("Global shortcut to capture the part of the screen you select")
                SettingsRow("Continue in Notch", symbol: "arrow.uturn.backward") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .notch)
                }
                .help("Global shortcut to open the notch where you left it, or your last page when River is in front")
                SettingsRow("Search in Notch", symbol: "magnifyingglass") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .search)
                }
                .help("Global shortcut to search in the notch, or in River when it is in front")
                SettingsRow("New Note in Notch", symbol: "square.and.pencil") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .note)
                }
                .help("Global shortcut to start a note in the notch, or in River when it is in front")
            }
            SettingsGroup(
                "Permissions", note: needsReopening ? "Already allowed? macOS applies it after River reopens." : nil
            ) {
                SettingsRow("Accessibility", symbol: "text.alignleft") {
                    status(for: .accessibility)
                }
                .help("Reads the text of the window you capture")
                SettingsRow("Screen Recording", symbol: "camera.viewfinder") {
                    status(for: .screenRecording)
                }
                .help("Takes a picture of the window you capture")
                if chrome.hasBrowser {
                    SettingsRow("Chrome Extension", symbol: "puzzlepiece.extension") {
                        if chrome.isConnected {
                            Chip(text: "Connected", symbol: "checkmark")
                        } else {
                            Button("Add to Chrome", action: chrome.add).buttonStyle(.raised)
                        }
                    }
                    .help("Reads the pages you capture in Chrome")
                }
                if needsReopening {
                    SettingsRow("Reopen River", symbol: "arrow.clockwise") {
                        Button("Reopen", action: relaunch).buttonStyle(.raised)
                    }
                }
            }
        }
        .padding(EdgeInsets(top: close == nil ? 24 : 10, leading: 24, bottom: 24, trailing: 24))
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: appearance) { appearance.apply() }
        .task { await imports.watch(queue) }
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                await chrome.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var updateStatus: String {
        if let version = updates.availableVersion {
            "\(version) available"
        } else {
            updates.currentVersion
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
                Text(monitor.refusal ?? (monitor.held.isEmpty ? "Press shortcut…" : monitor.held))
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
                    .help("Press a shortcut, hold and let go of two or more modifier keys, tap one of them twice, or press Esc to cancel")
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
                        .background(Palette.chip, in: Control.shape)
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
                if key == current {
                    stop()
                } else if monitor.systemKeys.contains(key) {
                    monitor.refuse("Used by macOS")
                } else if shortcuts.isTaken(key, besides: target) {
                    monitor.refuse("Used by River")
                } else {
                    shortcuts.update(target, to: key)
                    stop()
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
    private(set) var refusal: String?
    @ObservationIgnored private(set) var systemKeys: [HotKey] = []

    @ObservationIgnored private var modifiers: HotKey.Modifiers = []
    @ObservationIgnored private var systemKeysOff: UnsafeMutableRawPointer?
    @ObservationIgnored private var recording = ChordRecording()
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var clickMonitor: Any?

    func start(onKey: @escaping @MainActor (HotKey) -> Void, onCancel: @escaping @MainActor () -> Void) {
        stop()
        systemKeys = HotKey.usedByMacOS()
        systemKeysOff = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let isModifiers = event.type == .flagsChanged
            let keyCode = UInt32(event.keyCode)
            let modifiers = HotKey.Modifiers(eventFlags: event.modifierFlags)
            let handled = MainActor.assumeIsolated { () -> Bool in
                if isModifiers {
                    self?.changed(to: modifiers, onKey: onKey)
                    return false
                }
                self?.recording.interrupted()
                self?.refusal = nil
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

    func refuse(_ reason: String) {
        refusal = reason
        NSSound.beep()
    }

    func stop() {
        if let systemKeysOff {
            PopSymbolicHotKeyMode(systemKeysOff)
        }
        systemKeysOff = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        keyMonitor = nil
        clickMonitor = nil
        recording.interrupted()
        modifiers = []
        held = ""
        refusal = nil
    }

    private func changed(to modifiers: HotKey.Modifiers, onKey: @MainActor (HotKey) -> Void) {
        if !modifiers.isSubset(of: self.modifiers) {
            refusal = nil
        }
        self.modifiers = modifiers
        held = modifiers.symbols
        if let chord = recording.changed(to: modifiers) {
            onKey(chord)
        }
    }
}
