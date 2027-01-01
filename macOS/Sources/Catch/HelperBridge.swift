import AppKit
import Observation
import OSLog
import RiverDesign
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor @Observable
final class LibraryRequest {
    enum Action {
        case open(Item.ID)
        case search(String, LibraryModel.Filter)
        case startSearch
        case newNote
        case importFiles
        case reopenLast
    }

    private(set) var count = 0
    private var pending: Action?

    func ask(_ action: Action) {
        pending = action
        count += 1
    }

    func consume() -> Action? {
        defer { pending = nil }
        return pending
    }
}

@MainActor @Observable
final class ShortcutStore {
    private(set) var hotKeys = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, HotKey.load(for: $0)) })
    var recording: ShortcutAction? {
        didSet {
            let paused = recording != nil
            if paused != (oldValue != nil) {
                onRecordingChange(paused)
            }
        }
    }

    var isRecording: Bool {
        recording != nil
    }

    var onChange: @MainActor (ShortcutAction, HotKey) -> Void = { _, _ in }
    var onRecordingChange: @MainActor (Bool) -> Void = { _ in }

    subscript(action: ShortcutAction) -> HotKey {
        hotKeys[action] ?? action.fallback
    }

    func isTaken(_ hotKey: HotKey, besides action: ShortcutAction) -> Bool {
        hotKeys.contains { $0.key != action && $0.value == hotKey }
    }

    @discardableResult
    func update(_ action: ShortcutAction, to hotKey: HotKey) -> Bool {
        guard hotKey.isValid, !isTaken(hotKey, besides: action) else { return false }
        hotKeys[action] = hotKey
        hotKey.save(forKey: action.preferenceKey)
        onChange(action, hotKey)
        return true
    }

    @discardableResult
    func reset(_ action: ShortcutAction) -> Bool {
        update(action, to: action.fallback)
    }
}

enum RegionSelection: Sendable {
    case selected(CGRect, helperPID: pid_t?)
    case cancelled
    case unavailable
}

@MainActor
final class HelperBridge {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "HelperBridge")
    var onHelperConnect: @MainActor () -> Void = {}
    private let socketURL: URL
    private var server: HelperServer?
    private var process: Process?
    private var lifecycleTask: Task<Void, Never>?
    private var isStopping = false
    private var isConnected = false
    private var restarts = 0
    private var regionSelection: (id: UUID, continuation: CheckedContinuation<RegionSelection, Never>)?
    private var hotKeys = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, HotKey.load(for: $0)) })
    private var isShortcutPaused = false
    private var appearance = Appearance.saved.rawValue
    private var modelStatus = HelperModelStatus.preparing
    private var userTags: [String] = []
    private(set) var tip: HelperTip?

    init(socketURL: URL = HelperServer.socket) {
        self.socketURL = socketURL
    }

    func start(onEvent: @escaping @MainActor (HelperEvent) -> Void) {
        guard server == nil else { return }
        isStopping = false
        restarts = 0
        let server = HelperServer(
            socket: socketURL,
            onConnect: { [weak self] in
                await MainActor.run {
                    self?.isConnected = true
                    self?.syncState()
                    self?.onHelperConnect()
                }
            },
            onDisconnect: { [weak self] in
                await MainActor.run {
                    self?.isConnected = false
                    self?.finishRegionSelection(.unavailable)
                }
            },
            onEvent: { event in
                await MainActor.run {
                    onEvent(event)
                }
            }
        )
        self.server = server
        let previous = lifecycleTask
        lifecycleTask = Task { [weak self] in
            await previous?.value
            guard let self, self.server === server, !self.isStopping else { return }
            do {
                try await server.start()
                guard self.server === server, !self.isStopping else {
                    await server.stop()
                    return
                }
                self.launchHelper()
            } catch {
                self.logger.error("Could not start RiverHelper server: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stop() {
        isStopping = true
        isConnected = false
        finishRegionSelection(.unavailable)
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
        let server = self.server
        self.server = nil
        let previous = lifecycleTask
        lifecycleTask = Task {
            await previous?.value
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

    func showTip(_ tip: HelperTip?) {
        guard tip != self.tip else { return }
        self.tip = tip
        send(.showTip(tip))
    }

    func selectRegion() async -> RegionSelection {
        guard isConnected, server != nil else { return .unavailable }
        finishRegionSelection(.cancelled)
        let requestID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .cancelled)
                    return
                }
                regionSelection = (requestID, continuation)
                yieldToHelper()
                send(.selectRegion(requestID: requestID))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.regionSelection?.id == requestID else { return }
                self.send(.cancelRegionSelection)
                self.finishRegionSelection(.cancelled)
            }
        }
    }

    func handleRegionSelected(requestID: UUID, rect: HelperRect?) {
        guard regionSelection?.id == requestID else { return }
        if let rect {
            finishRegionSelection(.selected(rect.cgRect, helperPID: process?.processIdentifier))
        } else {
            finishRegionSelection(.cancelled)
        }
    }

    private func finishRegionSelection(_ result: RegionSelection) {
        guard let pending = regionSelection else { return }
        regionSelection = nil
        pending.continuation.resume(returning: result)
    }

    func setHotKey(_ action: ShortcutAction, _ hotKey: HotKey) {
        hotKeys[action] = hotKey
        send(.setHotKey(action, hotKey))
    }

    func press(_ action: ShortcutAction) {
        if !action.isCapture {
            yieldToHelper()
        }
        send(.press(action))
    }

    private func yieldToHelper() {
        guard NSApp.isActive, let pid = process?.processIdentifier, let helper = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: helper)
    }

    func setShortcutPaused(_ paused: Bool) {
        isShortcutPaused = paused
        send(.setShortcutPaused(paused))
    }

    func setAppearance(_ appearance: Appearance) {
        self.appearance = appearance.rawValue
        send(.setAppearance(appearance.rawValue))
    }

    func setModelStatus(_ status: HelperModelStatus) {
        modelStatus = status
        send(.setModelStatus(status))
    }

    func setUserTags(_ tags: [String]) {
        userTags = tags
        send(.setUserTags(tags))
    }

    func dismissNotch() {
        send(.dismissNotch)
    }

    func sendNotchSearchResults(requestID: UUID, matches: [HelperEntry], isSearchingMeaning: Bool) {
        send(.notchSearchResults(requestID: requestID, matches: matches, isSearchingMeaning: isSearchingMeaning))
    }

    func sendNotchSimilarResults(requestID: UUID, similar: [HelperEntry]) {
        send(.notchSimilarResults(requestID: requestID, similar: similar))
    }

    func sendNotchThumbnailResult(requestID: UUID, fileID: String, maxSide: Int, data: Data?) {
        send(.notchThumbnailResult(requestID: requestID, fileID: fileID, maxSide: maxSide, data: data))
    }

    func sendNotchNoteReply(requestID: UUID, _ reply: HelperNoteReply) {
        send(.notchNoteReply(requestID: requestID, reply))
    }

    func sendNotchChanged(requestID: UUID, succeeded: Bool) {
        send(.notchChanged(requestID: requestID, succeeded: succeeded))
    }

    func sendNotchImported(requestID: UUID, _ added: HelperImport) {
        send(.notchImported(requestID: requestID, added))
    }

    func notifyLibraryUpdated() {
        send(.libraryUpdated)
    }

    private func syncState() {
        restarts = 0
        for (action, hotKey) in hotKeys {
            send(.setHotKey(action, hotKey))
        }
        send(.setShortcutPaused(isShortcutPaused))
        send(.setAppearance(appearance))
        send(.setModelStatus(modelStatus))
        send(.setUserTags(userTags))
        send(.showTip(tip))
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
