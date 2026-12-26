import AppKit
import Foundation
import ImageIO
import Observation
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor @Observable
final class NotchBridge: ItemStore, LinkImports {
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
    @ObservationIgnored private(set) lazy var notes = RemoteNotes(
        ask: { [weak self] request in
            await self?.request(isCancellable: false) { .notchNote(requestID: $0, request) }
        },
        picture: { [weak self] file, maxSide in
            await self?.fetchThumbnail(file: file, maxSide: maxSide)
        }
    )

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

    func importFilesInApp() {
        sendEvent(.importFiles(tag: search.request.tag, origin: search.request.origin))
    }

    func save(_ link: URL, tags: [String]) async -> ImportQueue.Outcome {
        await change(.saveLink(link, tags: tags)) ? .saved : .failed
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
        case .notchNoteReply(let requestID, let reply):
            answer(requestID, with: reply)
        case .notchChanged(let requestID, let succeeded):
            answer(requestID, with: succeeded)
        case .libraryUpdated:
            notes.changed()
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
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
