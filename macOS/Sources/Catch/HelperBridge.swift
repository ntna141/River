import AppKit
import Observation
import OSLog
import RiverHelperKit
import RiverKit

@MainActor @Observable
final class OpenItemRequest {
    private(set) var opens = 0
    private var pendingID: Item.ID?
    private var pendingQuery: String?

    func open(_ id: Item.ID) {
        pendingID = id
        opens += 1
    }

    func search(_ query: String) {
        pendingQuery = query
        opens += 1
    }

    func consumeQuery() -> String? {
        guard let query = pendingQuery else { return nil }
        pendingQuery = nil
        return query
    }

    func consume() -> Item.ID? {
        guard let id = pendingID else { return nil }
        pendingID = nil
        return id
    }
}

@MainActor @Observable
final class ShortcutStore {
    enum Target: Equatable {
        case open
        case newNote
    }

    private(set) var open: HotKey
    private(set) var newNote: HotKey
    var recording: Target? {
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

    var onOpenChange: @MainActor (HotKey) -> Void = { _ in }
    var onNewNoteChange: @MainActor (HotKey) -> Void = { _ in }
    var onRecordingChange: @MainActor (Bool) -> Void = { _ in }

    init() {
        open = HotKey.load(forKey: HotKey.preferenceKey, default: .defaultOpen)
        newNote = HotKey.load(forKey: HotKey.newNotePreferenceKey, default: .defaultNewNote)
    }

    func updateOpen(_ hotKey: HotKey) {
        guard hotKey.isValid else { return }
        open = hotKey
        hotKey.save(forKey: HotKey.preferenceKey)
        onOpenChange(hotKey)
    }

    func resetOpen() {
        updateOpen(.defaultOpen)
    }

    func updateNewNote(_ hotKey: HotKey) {
        guard hotKey.isValid else { return }
        newNote = hotKey
        hotKey.save(forKey: HotKey.newNotePreferenceKey)
        onNewNoteChange(hotKey)
    }

    func resetNewNote() {
        updateNewNote(.defaultNewNote)
    }
}

@MainActor
final class HelperBridge {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "HelperBridge")
    private let socketURL: URL
    private var server: HelperServer?
    private var process: Process?
    private var lifecycleTask: Task<Void, Never>?
    private var isStopping = false
    private var restarts = 0
    private var openHotKey = HotKey.load(forKey: HotKey.preferenceKey, default: .defaultOpen)
    private var newNoteHotKey = HotKey.load(forKey: HotKey.newNotePreferenceKey, default: .defaultNewNote)
    private var isShortcutPaused = false
    private var appearance = Appearance.saved.rawValue
    private var modelStatus = HelperModelStatus.preparing
    private var userTags: [String] = []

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

    func setOpenHotKey(_ hotKey: HotKey) {
        openHotKey = hotKey
        send(.setOpenHotKey(hotKey))
    }

    func setNewNoteHotKey(_ hotKey: HotKey) {
        newNoteHotKey = hotKey
        send(.setNewNoteHotKey(hotKey))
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

    func sendNotchItemDetail(requestID: UUID, detail: HelperItemDetail?) {
        send(.notchItemDetail(requestID: requestID, detail: detail))
    }

    func sendNotchNoteSaved(requestID: UUID, itemID: String, text: String?, version: Data?) {
        send(.notchNoteSaved(requestID: requestID, itemID: itemID, text: text, version: version))
    }

    func notifyLibraryUpdated() {
        send(.libraryUpdated)
    }

    private func syncState() {
        restarts = 0
        send(.setOpenHotKey(openHotKey))
        send(.setNewNoteHotKey(newNoteHotKey))
        send(.setShortcutPaused(isShortcutPaused))
        send(.setAppearance(appearance))
        send(.setModelStatus(modelStatus))
        send(.setUserTags(userTags))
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
