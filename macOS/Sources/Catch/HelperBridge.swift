import AppKit
import Observation
import OSLog
import RiverHelperKit

@MainActor @Observable
final class ShortcutStore {
    private(set) var open: HotKey
    var isRecording = false {
        didSet {
            onRecordingChange(isRecording)
        }
    }

    var onOpenChange: @MainActor (HotKey) -> Void = { _ in }
    var onRecordingChange: @MainActor (Bool) -> Void = { _ in }

    init() {
        open = HotKey.load()
    }

    func updateOpen(_ hotKey: HotKey) {
        guard hotKey.isValid else { return }
        open = hotKey
        hotKey.save()
        onOpenChange(hotKey)
    }

    func resetOpen() {
        updateOpen(.defaultOpen)
    }
}

@MainActor
final class HelperBridge {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "HelperBridge")
    private let socketURL: URL
    private var server: HelperServer?
    private var process: Process?
    private var isStopping = false
    private var restarts = 0
    private var openHotKey = HotKey.load()
    private var isShortcutPaused = false
    private var appearance = Appearance.saved.rawValue

    init(socketURL: URL = HelperServer.socket) {
        self.socketURL = socketURL
    }

    func start(onEvent: @escaping @MainActor (HelperEvent) -> Void) {
        isStopping = false
        restarts = 0
        let server = HelperServer(
            socket: socketURL,
            onConnect: { [weak self] in
                await MainActor.run {
                    self?.syncState()
                }
            },
            onEvent: { event in
                await MainActor.run {
                    onEvent(event)
                }
            }
        )
        self.server = server
        Task {
            do {
                try await server.start()
                launchHelper()
            } catch {
                logger.error("Could not start RiverHelper server: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stop() {
        isStopping = true
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
        let server = self.server
        self.server = nil
        Task {
            await server?.stop()
        }
    }

    func showFrame(around rect: CGRect) {
        send(.showFrame(HelperRect(rect)))
    }

    func finishFrame() {
        send(.finishFrame)
    }

    func showPopup(over rect: CGRect, _ message: HelperPopupMessage = .caught) {
        send(.showPopup(HelperRect(rect), message))
    }

    func setOpenHotKey(_ hotKey: HotKey) {
        openHotKey = hotKey
        send(.setOpenHotKey(hotKey))
    }

    func setShortcutPaused(_ paused: Bool) {
        isShortcutPaused = paused
        send(.setShortcutPaused(paused))
    }

    func setAppearance(_ appearance: Appearance) {
        self.appearance = appearance.rawValue
        send(.setAppearance(appearance.rawValue))
    }

    private func syncState() {
        restarts = 0
        send(.setOpenHotKey(openHotKey))
        send(.setShortcutPaused(isShortcutPaused))
        send(.setAppearance(appearance))
    }

    private func send(_ command: HelperCommand) {
        guard let server else { return }
        Task {
            await server.send(command)
        }
    }

    private func launchHelper() {
        guard !isStopping else { return }
        let executable = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/RiverHelper.app/Contents/MacOS/RiverHelper")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            logger.error("RiverHelper executable missing at \(executable.path, privacy: .public)")
            return
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "--socket", socketURL.path,
            "--parent", String(ProcessInfo.processInfo.processIdentifier),
        ]
        process.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                guard let self, self.process === terminated else { return }
                self.process = nil
                guard !self.isStopping, self.restarts < 5 else { return }
                self.restarts += 1
                try? await Task.sleep(for: .milliseconds(300))
                self.launchHelper()
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            logger.error("Could not launch RiverHelper: \(String(describing: error), privacy: .public)")
        }
    }
}
