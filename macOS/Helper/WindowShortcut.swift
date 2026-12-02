import AppKit
import Carbon.HIToolbox
import RiverHelperKit

@MainActor
final class WindowShortcut {
    private static let signature: OSType = 0x52495652
    private static let hotKeyID: UInt32 = 1

    private var hotKey: HotKey
    private var isPaused = false
    private let onPress: @MainActor () -> Void
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?

    init(hotKey: HotKey, onPress: @escaping @MainActor () -> Void) {
        self.hotKey = hotKey
        self.onPress = onPress
        installHandler()
        register()
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    func update(_ hotKey: HotKey) {
        guard self.hotKey != hotKey else { return }
        self.hotKey = hotKey
        if !isPaused {
            register()
        }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            unregister()
        } else {
            register()
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &id
                )
                guard status == noErr, id.signature == WindowShortcut.signature, id.id == WindowShortcut.hotKeyID else {
                    return OSStatus(eventNotHandledErr)
                }
                let shortcut = Unmanaged<WindowShortcut>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    shortcut.onPress()
                }
                return noErr
            },
            1,
            &eventType,
            pointer,
            &handlerRef
        )
    }

    private func register() {
        unregister()
        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyID)
        RegisterEventHotKey(
            hotKey.keyCode,
            hotKey.modifiers.carbon,
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }
}
