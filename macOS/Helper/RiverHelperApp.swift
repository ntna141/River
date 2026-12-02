import AppKit
import RiverHelperKit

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
    private var openHotKey = HotKey.load()
    private var shortcut: WindowShortcut?
    private var statusItem: StatusItem?
    private var client: HelperClient?
    private var parentWatcher: DispatchSourceProcess?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        let socketURL = Self.argument("--socket", in: arguments).map(URL.init(fileURLWithPath:)) ?? HelperServer.socket
        if let parent = Self.argument("--parent", in: arguments).flatMap(pid_t.init) {
            watchParent(parent)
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

        shortcut = WindowShortcut(hotKey: openHotKey) { [weak self] in
            self?.send(.toggleRiver)
        }

        statusItem = StatusItem(
            openHotKey: { [weak self] in self?.openHotKey ?? .defaultOpen },
            onOpen: { [weak self] in self?.send(.openRiver) },
            onCatch: { [weak self] in self?.send(.catchWindow) },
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

    private func send(_ event: HelperEvent) {
        guard let client else { return }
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
        case .setOpenHotKey(let hotKey):
            openHotKey = hotKey
            shortcut?.update(hotKey)
        case .setShortcutPaused(let paused):
            shortcut?.setPaused(paused)
        case .setAppearance(let raw):
            NSApp.appearance = switch raw {
            case "light": NSAppearance(named: .aqua)
            case "dark": NSAppearance(named: .darkAqua)
            default: nil
            }
        }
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
