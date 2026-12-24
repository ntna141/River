import AppKit
import Carbon.HIToolbox
import RiverHelperLink

@MainActor
final class WindowShortcut {
    private static let signature: OSType = 0x52495652

    private var hotKeys: [ShortcutAction: HotKey]
    private var isPaused = false
    private let onPress: @MainActor (ShortcutAction) -> Void
    nonisolated(unsafe) private var refs: [ShortcutAction: EventHotKeyRef] = [:]
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?

    init(_ hotKeys: [ShortcutAction: HotKey], onPress: @escaping @MainActor (ShortcutAction) -> Void) {
        self.hotKeys = hotKeys
        self.onPress = onPress
        installHandler()
        registerAll()
    }

    deinit {
        for ref in refs.values {
            UnregisterEventHotKey(ref)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    func update(_ action: ShortcutAction, to hotKey: HotKey) {
        guard hotKeys[action] != hotKey else { return }
        hotKeys[action] = hotKey
        if !isPaused {
            register(action)
        }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            ShortcutAction.allCases.forEach(unregister)
        } else {
            registerAll()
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
                let actions = ShortcutAction.allCases
                guard status == noErr, id.signature == WindowShortcut.signature, actions.indices.contains(Int(id.id)) else {
                    return OSStatus(eventNotHandledErr)
                }
                let shortcut = Unmanaged<WindowShortcut>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    shortcut.onPress(actions[Int(id.id)])
                }
                return noErr
            },
            1,
            &eventType,
            pointer,
            &handlerRef
        )
    }

    private func registerAll() {
        ShortcutAction.allCases.forEach(register)
    }

    private func register(_ action: ShortcutAction) {
        unregister(action)
        guard let hotKey = hotKeys[action], let keyCode = hotKey.keyCode,
              let index = ShortcutAction.allCases.firstIndex(of: action)
        else { return }
        var ref: EventHotKeyRef?
        RegisterEventHotKey(
            keyCode,
            hotKey.modifiers.carbon,
            EventHotKeyID(signature: Self.signature, id: UInt32(index)),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        refs[action] = ref
    }

    private func unregister(_ action: ShortcutAction) {
        if let ref = refs.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
    }
}
