import AppKit
import RiverHelperLink

@main
enum RiverHelperLaunch {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = HelperAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private let frame = CatchFrame()
    private let popup = CatchPopup()
    private lazy var tip = CatchTip { [weak self] in self?.send($0) }
    private let region = RegionOverlay()
    private var hotKeys = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, HotKey.load(for: $0)) })
    private var shortcut: WindowShortcut?
    private var statusItem: StatusItem?
    private var client: HelperClient?
    private var bridge: NotchBridge?
    private var notch: NotchPanelController?
    private var parentWatcher: DispatchSourceProcess?
    private var river: NSRunningApplication?
    #if DEBUG
    private var preview: NotchPreview?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()

        let arguments = CommandLine.arguments
        #if DEBUG
        if let scene = Self.argument("--preview", in: arguments).flatMap(NotchPreview.Scene.init(rawValue:)) {
            startPreview(
                scene, appearance: Self.argument("--appearance", in: arguments), isHidden: arguments.contains("--hidden")
            )
            return
        }
        #endif
        let socketURL = Self.argument("--socket", in: arguments).map(URL.init(fileURLWithPath:)) ?? HelperServer.socket
        if let parent = Self.argument("--parent", in: arguments).flatMap(pid_t.init) {
            watchParent(parent)
            river = NSRunningApplication(processIdentifier: parent)
        }

        let client = HelperClient(
            socket: socketURL,
            onCommand: { [weak self] command in
                await MainActor.run {
                    self?.handle(command)
                }
            },
            onDisconnect: {
                await MainActor.run {
                    NSApp.terminate(nil)
                }
            }
        )
        self.client = client

        let bridge = NotchBridge { [weak self] event in
            self?.send(event)
        }
        self.bridge = bridge

        let notch = NotchPanelController(bridge: bridge)
        self.notch = notch

        shortcut = WindowShortcut(hotKeys) { [weak self] action in
            self?.pressedShortcut(action)
        }

        statusItem = StatusItem(
            hotKey: { [weak self] action in self?.hotKeys[action] ?? action.fallback },
            onContinueNotch: { [weak self] in self?.notch?.openLast() },
            onSearchNotch: { [weak self] in self?.notch?.openSearch() },
            onNewNoteNotch: { [weak self] in self?.notch?.openNewNote() },
            onOpen: { [weak self] in self?.send(.openRiver) },
            onCatch: { [weak self] in self?.send(.catchWindow) },
            onCatchRegion: { [weak self] in self?.send(.catchRegion) },
            onSettings: { [weak self] in self?.send(.openSettings) },
            onQuit: { [weak self] in self?.send(.quitRiver) }
        )

        Task {
            await client.connect()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        parentWatcher?.cancel()
        parentWatcher = nil
        let client = self.client
        self.client = nil
        Task {
            await client?.disconnect()
        }
    }

    #if DEBUG
    private func startPreview(_ scene: NotchPreview.Scene, appearance: String?, isHidden: Bool) {
        setAppearance(appearance)
        let preview = NotchPreview(scene: scene)
        self.preview = preview
        let bridge = NotchBridge { [weak self] event in
            Task { @MainActor in
                guard let self, let preview = self.preview else { return }
                for command in preview.reply(to: event) {
                    self.bridge?.handle(command)
                }
            }
        }
        self.bridge = bridge
        for command in preview.setup {
            bridge.handle(command)
        }
        let notch = NotchPanelController(bridge: bridge, isPinned: true, isHidden: isHidden)
        self.notch = notch
        preview.open(in: notch, bridge: bridge)
    }
    #endif

    private func setAppearance(_ raw: String?) {
        NSApp.appearance = switch raw {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    private func pressedShortcut(_ action: ShortcutAction) {
        if !action.isCapture, river?.isActive == true {
            send(.press(action))
        } else {
            pressed(action)
        }
    }

    private func pressed(_ action: ShortcutAction) {
        switch action {
        case .capture: send(.catchWindow)
        case .region: send(.catchRegion)
        case .notch: notch?.toggleLast()
        case .search: notch?.toggleSearch()
        case .note: notch?.toggleNewNote()
        }
    }

    private func send(_ event: HelperEvent) {
        guard let client else { return }
        switch event {
        case .openRiver, .openItem, .openSearch, .openSettings:
            if let river {
                NSApp.yieldActivation(to: river)
                river.activate(from: .current, options: [])
            }
        default:
            break
        }
        Task {
            await client.send(event)
        }
    }

    private func handle(_ command: HelperCommand) {
        switch command {
        case .showFrame(let rect):
            frame.show(around: rect.cgRect)
        case .finishFrame:
            frame.finish()
        case .showPopup(let rect, let message):
            popup.show(over: rect.cgRect, message)
        case .showTip(let tip):
            self.tip.show(tip, hotKeys: hotKeys)
        case .selectRegion(let requestID):
            notch?.dismiss("region capture")
            send(.interruptCatch)
            region.select { [weak self] rect in
                self?.send(.regionSelected(requestID: requestID, rect: rect.map(HelperRect.init)))
            }
        case .cancelRegionSelection:
            region.cancel()
        case .setHotKey(let action, let hotKey):
            hotKeys[action] = hotKey
            shortcut?.update(action, to: hotKey)
        case .setShortcutPaused(let paused):
            shortcut?.setPaused(paused)
        case .setAppearance(let raw):
            setAppearance(raw)
        case .dismissNotch:
            notch?.dismiss("River became active")
        case .press(let action):
            pressed(action)
        case .setModelStatus, .setUserTags, .notchSearchResults, .notchSimilarResults, .notchThumbnailResult,
             .notchNoteReply, .notchChanged, .notchImported, .libraryUpdated:
            bridge?.handle(command)
        }
    }

    private func installEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func watchParent(_ pid: pid_t) {
        if kill(pid, 0) != 0 {
            NSApp.terminate(nil)
            return
        }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        parentWatcher = source
    }

    private static func argument(_ flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
