import AppKit
import Carbon.HIToolbox
import RiverHelperKit

@MainActor
final class WindowShortcut {
    private static let signature: OSType = 0x52495652
    private static let openID: UInt32 = 1
    private static let newNoteID: UInt32 = 2

    private var openHotKey: HotKey
    private var newNoteHotKey: HotKey
    private var isPaused = false
    private let onOpen: @MainActor () -> Void
    private let onNewNote: @MainActor () -> Void
    nonisolated(unsafe) private var openRef: EventHotKeyRef?
    nonisolated(unsafe) private var newNoteRef: EventHotKeyRef?
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?

    init(
        open: HotKey,
        newNote: HotKey,
        onOpen: @escaping @MainActor () -> Void,
        onNewNote: @escaping @MainActor () -> Void
    ) {
        self.openHotKey = open
        self.newNoteHotKey = newNote
        self.onOpen = onOpen
        self.onNewNote = onNewNote
        installHandler()
        registerAll()
    }

    deinit {
        if let openRef {
            UnregisterEventHotKey(openRef)
        }
        if let newNoteRef {
            UnregisterEventHotKey(newNoteRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    func updateOpen(_ hotKey: HotKey) {
        guard openHotKey != hotKey else { return }
        openHotKey = hotKey
        if !isPaused {
            registerOpen()
        }
    }

    func updateNewNote(_ hotKey: HotKey) {
        guard newNoteHotKey != hotKey else { return }
        newNoteHotKey = hotKey
        if !isPaused {
            registerNewNote()
        }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            unregisterAll()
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
                guard status == noErr, id.signature == WindowShortcut.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let shortcut = Unmanaged<WindowShortcut>.fromOpaque(userData).takeUnretainedValue()
                switch id.id {
                case WindowShortcut.openID:
                    MainActor.assumeIsolated {
                        shortcut.onOpen()
                    }
                    return noErr
                case WindowShortcut.newNoteID:
                    MainActor.assumeIsolated {
                        shortcut.onNewNote()
                    }
                    return noErr
                default:
                    return OSStatus(eventNotHandledErr)
                }
            },
            1,
            &eventType,
            pointer,
            &handlerRef
        )
    }

    private func registerAll() {
        registerOpen()
        registerNewNote()
    }

    private func unregisterAll() {
        unregisterOpen()
        unregisterNewNote()
    }

    private func registerOpen() {
        unregisterOpen()
        let id = EventHotKeyID(signature: Self.signature, id: Self.openID)
        RegisterEventHotKey(
            openHotKey.keyCode,
            openHotKey.modifiers.carbon,
            id,
            GetApplicationEventTarget(),
            0,
            &openRef
        )
    }

    private func registerNewNote() {
        unregisterNewNote()
        let id = EventHotKeyID(signature: Self.signature, id: Self.newNoteID)
        RegisterEventHotKey(
            newNoteHotKey.keyCode,
            newNoteHotKey.modifiers.carbon,
            id,
            GetApplicationEventTarget(),
            0,
            &newNoteRef
        )
    }

    private func unregisterOpen() {
        if let openRef {
            UnregisterEventHotKey(openRef)
            self.openRef = nil
        }
    }

    private func unregisterNewNote() {
        if let newNoteRef {
            UnregisterEventHotKey(newNoteRef)
            self.newNoteRef = nil
        }
    }
}
