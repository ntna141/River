import AppKit
import Carbon.HIToolbox
import RiverDesign
import RiverHelperLink
import RiverMacCapture
import SwiftUI

struct ShortcutRecorder: View {
    let shortcuts: ShortcutStore
    let target: ShortcutAction
    var title: String?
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
                    Text(title ?? current.label)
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
