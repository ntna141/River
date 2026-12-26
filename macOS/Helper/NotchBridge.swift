import AppKit
import Foundation
import ImageIO
import Observation
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor @Observable
final class NotchBridge: ItemStore {
    private static let searchLimit = 30

    var search = NotchSearch(limit: searchLimit) {
        didSet {
            guard search.request != oldValue.request else { return }
            isEmpty = false
            runSearch()
        }
    }

    private(set) var matches: [LibraryEntry] = []
    private(set) var similar: [LibraryEntry] = []
    private(set) var userTags: [String] = []
    private(set) var isSearchingMeaning = false
    private(set) var modelStatus: HelperModelStatus = .preparing
    private(set) var isEmpty = false

    var isVisible = false

    private let sendEvent: @MainActor (HelperEvent) -> Void
    private var activeSearchID: UUID?
    private var isHoldingUpdates = false
    private var hasPendingRefresh = false
    private var waiters: [UUID: Any] = [:]

    let riverAppIcon: NSImage? = {
        let helperURL = Bundle.main.bundleURL
        let parentApp = helperURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if parentApp.pathExtension == "app", FileManager.default.fileExists(atPath: parentApp.path) {
            return NSWorkspace.shared.icon(forFile: parentApp.path)
        }
        return NSApp.applicationIconImage
    }()

    init(sendEvent: @escaping @MainActor (HelperEvent) -> Void) {
        self.sendEvent = sendEvent
    }

    func runSearch() {
        let id = UUID()
        activeSearchID = id
        if !search.request.isSearch {
            similar = []
            isSearchingMeaning = false
        }
        let request = search.request
        sendEvent(.notchSearch(requestID: id, query: request.query, tag: request.tag, origin: request.origin, limit: request.limit))
    }

    func refreshIfVisible() {
        guard isVisible else { return }
        runSearch()
    }

    func toggle(_ name: String) {
        search.toggle(name, isTag: userTags.contains(name))
    }

    func pick(_ name: String, from entry: LibraryEntry?) {
        search.pick(name, isTag: true, from: entry)
    }

    func interruptCatch() {
        sendEvent(.interruptCatch)
    }

    func opened(note: Bool) {
        sendEvent(.notchOpened(note: note))
    }

    func openInApp(_ id: Item.ID? = nil) {
        if let id {
            sendEvent(.openItem(id.rawValue))
        } else {
            sendEvent(.openRiver)
        }
    }

    func openSearchInApp() {
        sendEvent(.openSearch(query: search.query, tag: search.request.tag, origin: search.request.origin))
    }

    func holdUpdates() {
        isHoldingUpdates = true
    }

    func releaseUpdates() {
        guard isHoldingUpdates else { return }
        isHoldingUpdates = false
        if hasPendingRefresh {
            hasPendingRefresh = false
            refreshIfVisible()
        }
    }

    func setPinned(_ isPinned: Bool, _ id: Item.ID) async -> Bool {
        await change(.pin(itemID: id.rawValue, isPinned: isPinned))
    }

    func movePin(_ id: Item.ID, after previous: Item.ID?, before next: Item.ID?) async -> Bool {
        let shown = matches
        matches = matches.movingPin(id, after: previous, before: next)
        if await change(.movePin(itemID: id.rawValue, afterID: previous?.rawValue, beforeID: next?.rawValue)) {
            return true
        }
        matches = shown
        return false
    }

    func tag(_ ids: Set<Item.ID>, with tag: String) async -> Bool {
        await change(.tag(itemIDs: ids.map(\.rawValue), tag: tag))
    }

    func untag(_ ids: Set<Item.ID>, from tag: String) async -> Bool {
        await change(.untag(itemIDs: ids.map(\.rawValue), tag: tag))
    }

    func setTag(_ tag: String, on id: Item.ID, add: Bool) {
        Task {
            _ = add ? await self.tag([id], with: tag) : await untag([id], from: tag)
        }
    }

    func delete(_ ids: Set<Item.ID>) async -> Bool {
        guard await change(.delete(itemIDs: ids.map(\.rawValue))) else { return false }
        matches.removeAll { ids.contains($0.id) }
        similar.removeAll { ids.contains($0.id) }
        return true
    }

    func restore(_ ids: Set<Item.ID>) async -> Bool {
        await change(.restore(itemIDs: ids.map(\.rawValue)))
    }

    func copyText(of entry: LibraryEntry) async -> Bool {
        await change(.copyText(itemID: entry.id.rawValue))
    }

    func copyImage(_ file: FileID) async -> Bool {
        await change(.copyImage(fileID: file.rawValue))
    }

    private func change(_ change: HelperChange) async -> Bool {
        await request(isCancellable: false) { .notchChange(requestID: $0, change) } ?? false
    }

    func retryModel() {
        sendEvent(.retryModel)
    }

    func fetchThumbnailData(file: FileID, maxSide: Int) async -> Data? {
        await request { .notchThumbnail(requestID: $0, fileID: file.rawValue, maxSide: maxSide) }
    }

    func fetchThumbnail(file: FileID, maxSide: Int) async -> CGImage? {
        guard let data = await fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
        return await Self.decodeImage(data)
    }

    func createNote(text: String) async -> HelperItemDetail? {
        await request(isCancellable: false) { .notchCreateNote(requestID: $0, text: text) }
    }

    func loadItem(_ itemID: Item.ID) async -> HelperItemDetail? {
        await request { .notchLoadItem(requestID: $0, itemID: itemID.rawValue) }
    }

    func saveNote(id itemID: Item.ID, text: String, version: Data) async -> (text: String, version: Data)? {
        await request(isCancellable: false) {
            .notchSaveNote(requestID: $0, itemID: itemID.rawValue, text: text, version: version)
        }
    }

    func addPicture(_ picture: EncodedCatch, to itemID: Item.ID) async -> HelperPicture? {
        await request(isCancellable: false) {
            .notchAddPicture(
                requestID: $0, itemID: itemID.rawValue, path: picture.file.path, type: picture.type.identifier
            )
        }
    }

    private func request<Reply: Sendable>(isCancellable: Bool = true, _ event: (UUID) -> HelperEvent) async -> Reply? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Reply?, Never>) in
                if isCancellable, Task.isCancelled {
                    continuation.resume(returning: nil)
                    return
                }
                waiters[id] = continuation
                sendEvent(event(id))
            }
        } onCancel: {
            guard isCancellable else { return }
            Task { @MainActor [weak self] in
                self?.answer(id, with: Reply?.none)
            }
        }
    }

    private func answer<Reply: Sendable>(_ id: UUID, with reply: Reply?) {
        guard let continuation = waiters[id] as? CheckedContinuation<Reply?, Never> else { return }
        waiters[id] = nil
        continuation.resume(returning: reply)
    }

    func handle(_ command: HelperCommand) {
        switch command {
        case .setModelStatus(let status):
            modelStatus = status
        case .setUserTags(let tags):
            userTags = tags
        case .notchSearchResults(let requestID, let found, let searchingMeaning):
            guard requestID == activeSearchID else { return }
            matches = found.map(LibraryEntry.init(helper:))
            isSearchingMeaning = searchingMeaning
            if !searchingMeaning {
                similar = []
            }
            isEmpty = found.isEmpty && !search.request.isSearch
        case .notchSimilarResults(let requestID, let found):
            guard requestID == activeSearchID else { return }
            similar = found.map(LibraryEntry.init(helper:))
            isSearchingMeaning = false
        case .notchThumbnailResult(let requestID, _, _, let data):
            answer(requestID, with: data)
        case .notchItemDetail(let requestID, let detail):
            answer(requestID, with: detail)
        case .notchNoteSaved(let requestID, _, let text, let version):
            let result: (text: String, version: Data)? = if let text, let version {
                (text, version)
            } else {
                nil
            }
            answer(requestID, with: result)
        case .notchPictureAdded(let requestID, let picture):
            answer(requestID, with: picture)
        case .notchChanged(let requestID, let succeeded):
            answer(requestID, with: succeeded)
        case .libraryUpdated:
            if isHoldingUpdates {
                hasPendingRefresh = true
            } else {
                refreshIfVisible()
            }
        default:
            break
        }
    }

    @concurrent
    private nonisolated static func decodeImage(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

@MainActor @Observable
final class NotchDraft {
    var text = "" {
        didSet {
            if text != oldValue, !isShowing {
                isSettled = false
                schedule()
            }
        }
    }

    var title: String {
        get { Titled(text).title }
        set {
            var note = Titled(text)
            note.title = newValue
            text = note.text
        }
    }

    var body: String {
        get { Titled(text).body }
        set {
            var note = Titled(text)
            note.body = newValue
            text = note.text
        }
    }

    private(set) var itemID: Item.ID?
    private(set) var entry: LibraryEntry?
    private(set) var pictures: [String: EditorPicture] = [:]
    private(set) var capturedText = ""
    private(set) var isLoaded = false
    private(set) var isGone = false
    private(set) var isSettled = true
    var pendingTags: [String] = []

    private let bridge: NotchBridge
    private let quiet: Duration
    private var version: Data?
    private var timer: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var isShowing = false

    init(bridge: NotchBridge, quiet: Duration = .milliseconds(500)) {
        self.bridge = bridge
        self.quiet = quiet
        isLoaded = true
    }

    init(bridge: NotchBridge, entry: LibraryEntry, quiet: Duration = .milliseconds(500)) {
        self.bridge = bridge
        self.quiet = quiet
        self.itemID = entry.id
        self.entry = entry
        isLoaded = false
    }

    func loadExisting() async {
        guard let itemID, !isLoaded else { return }
        guard let detail = await bridge.loadItem(itemID) else {
            isGone = true
            isLoaded = true
            return
        }
        entry = LibraryEntry(helper: detail.entry)
        pictures = Dictionary(
            detail.pictures.map { ($0.name, EditorPicture(helper: $0, itemID: itemID)) },
            uniquingKeysWith: { first, _ in first }
        )
        version = detail.version
        capturedText = detail.capturedText
        isGone = detail.isGone
        show(detail.text)
        isSettled = true
        isLoaded = true
    }

    func flush() async {
        timer?.cancel()
        await serialize { await self.save() }
    }

    func addPicture(_ data: Data) async -> String? {
        guard let encoded = try? await CatchEncoder.encode(picture: data) else { return nil }
        defer { try? FileManager.default.removeItem(at: encoded.file) }
        guard let itemID = await ensureCreatedAndFlush(),
              let added = await bridge.addPicture(encoded, to: itemID)
        else { return nil }
        pictures[added.name] = EditorPicture(helper: added, itemID: itemID)
        return added.name
    }

    private func ensureCreatedAndFlush() async -> Item.ID? {
        timer?.cancel()
        await serialize {
            if self.itemID == nil {
                await self.createNow(evenIfEmpty: true)
            } else {
                await self.save()
            }
        }
        return itemID
    }

    private func schedule() {
        timer?.cancel()
        timer = Task { [quiet] in
            try? await Task.sleep(for: quiet)
            if !Task.isCancelled {
                await flush()
            }
        }
    }

    private func save() async {
        if itemID == nil {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                isSettled = true
                return
            }
            await createNow(evenIfEmpty: false)
            return
        }
        while let id = itemID, let base = version, !isSettled {
            let typed = text
            guard let saved = await bridge.saveNote(id: id, text: typed, version: base) else {
                return
            }
            version = saved.version
            if text == typed {
                show(saved.text)
                isSettled = true
            }
        }
    }

    private func createNow(evenIfEmpty: Bool) async {
        let initial = text
        guard evenIfEmpty || !initial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isSettled = true
            return
        }
        guard let detail = await bridge.createNote(text: initial), let createdVersion = detail.version else {
            return
        }
        let createdID = Item.ID(rawValue: detail.entry.id)
        itemID = createdID
        entry = LibraryEntry(helper: detail.entry)
        version = createdVersion
        if !pendingTags.isEmpty {
            let queued = pendingTags
            pendingTags.removeAll()
            for tag in queued {
                bridge.setTag(tag, on: createdID, add: true)
            }
        }
        if text == initial {
            show(detail.text)
            isSettled = true
        } else {
            await save()
        }
    }

    private func serialize(_ work: @MainActor @escaping () async -> Void) async {
        while let active {
            await active.value
        }
        let task = Task {
            defer { self.active = nil }
            await work()
        }
        active = task
        await task.value
    }

    private func show(_ shown: String) {
        isShowing = true
        text = shown
        isShowing = false
    }
}
