import Foundation
import Observation
import OSLog
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor
final class NotchService {
    private let river: River
    private let helper: HelperBridge
    private let store: LibraryModel
    private let notes: NoteHost
    private let imports: ImportQueue?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "NotchService")
    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    private var searchTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private var modelTask: Task<Void, Never>?

    init(river: River, helper: HelperBridge, imports: ImportQueue?) {
        self.river = river
        self.helper = helper
        self.imports = imports
        store = LibraryModel(library: river.library)
        notes = NoteHost(library: river.library)
        helper.onHelperConnect = { [weak self] in
            Task { await self?.notes.endAllEditing() }
        }
        startObserving()
    }

    func stop() {
        searchTask?.cancel()
        updatesTask?.cancel()
        modelTask?.cancel()
    }

    private func entries(for found: [(Item, String)]) async -> [HelperEntry] {
        let fresh = await pictures.refreshed(for: found.map(\.0), in: river.library)
        guard !Task.isCancelled else { return [] }
        pictures.apply(fresh)
        let previews = await LibraryModel.capturedPreviews(for: found, pictures: pictures, in: river.library)
        return found.map { item, snippet in
            LibraryEntry(item: item, snippet: snippet, picture: pictures[item.id], captured: previews[item.id]).helperEntry
        }
    }

    func search(requestID: UUID, query: String, tag: String?, origin: String?, limit: Int) {
        searchTask?.cancel()
        let library = river.library
        let isSearch = !query.allSatisfy(\.isWhitespace)
        searchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let found: [(Item, String)] = isSearch
                    ? try await library.searchText(query, limit: limit, tagged: tag, origin: origin).map { ($0.item, $0.snippet) }
                    : try await library.items(limit: limit, tagged: tag, origin: origin, previewOnly: true).map { ($0, "") }
                let entries = await self.entries(for: found)
                guard !Task.isCancelled else { return }
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasEmbedder = await library.embedder != nil
                let willSearchMeaning = isSearch && trimmed.count >= LibraryModel.meaningMinimumLength && hasEmbedder
                self.helper.sendNotchSearchResults(requestID: requestID, matches: entries, isSearchingMeaning: willSearchMeaning)
                guard willSearchMeaning else { return }
                try? await Task.sleep(for: LibraryModel.meaningDelay)
                guard !Task.isCancelled else { return }
                let seen = Set(found.map(\.0.id))
                let hits = try await library.searchMeaning(query, limit: limit, tagged: tag, origin: origin)
                guard !Task.isCancelled else { return }
                let extra = hits.filter { !seen.contains($0.id) }.map { ($0.item, $0.snippet) }
                let similar = await self.entries(for: extra)
                guard !Task.isCancelled else { return }
                self.helper.sendNotchSimilarResults(requestID: requestID, similar: similar)
            } catch {
                guard !Task.isCancelled else { return }
                self.logger.error("Notch search failed: \(String(describing: error), privacy: .public)")
                self.helper.sendNotchSearchResults(requestID: requestID, matches: [], isSearchingMeaning: false)
            }
        }
    }

    func thumbnail(requestID: UUID, fileID: String, maxSide: Int) {
        Task {
            let data = await notes.thumbnail(of: FileID(rawValue: fileID), maxSide: maxSide)
            helper.sendNotchThumbnailResult(requestID: requestID, fileID: fileID, maxSide: maxSide, data: data)
        }
    }

    func note(requestID: UUID, _ request: HelperNoteRequest, created: @escaping @MainActor (Item.ID) -> Void = { _ in }) {
        Task {
            let reply = await notes.answer(request)
            if case .created(let entry, _, _) = reply {
                created(Item.ID(rawValue: entry.id))
            }
            helper.sendNotchNoteReply(requestID: requestID, reply)
        }
    }

    func change(requestID: UUID, _ change: HelperChange) {
        Task { [weak self] in
            guard let self else { return }
            helper.sendNotchChanged(requestID: requestID, succeeded: await perform(change))
        }
    }

    func importFiles(requestID: UUID, paths: [String], tags: [String]) {
        Task { [weak self] in
            guard let self else { return }
            let added = await imports?.add(paths.map { URL(fileURLWithPath: $0) }, tags: tags)
                ?? ImportQueue.Added(failure: "River could not import files")
            helper.sendNotchImported(
                requestID: requestID, HelperImport(saved: added.saved, duplicates: added.duplicates, failure: added.failure)
            )
        }
    }

    private func perform(_ change: HelperChange) async -> Bool {
        func items(_ ids: [String]) -> Set<Item.ID> { Set(ids.map(Item.ID.init(rawValue:))) }
        switch change {
        case .pin(let id, let isPinned):
            return await store.setPinned(isPinned, Item.ID(rawValue: id))
        case .movePin(let id, let previous, let next):
            return await store.movePin(
                Item.ID(rawValue: id), after: previous.map(Item.ID.init(rawValue:)), before: next.map(Item.ID.init(rawValue:))
            )
        case .tag(let ids, let tag):
            return await store.tag(items(ids), with: tag)
        case .untag(let ids, let tag):
            return await store.untag(items(ids), from: tag)
        case .delete(let ids):
            return await store.delete(items(ids))
        case .restore(let ids):
            return await store.restore(items(ids))
        case .copyText(let id):
            let id = Item.ID(rawValue: id)
            guard let item = try? await river.library.item(id) else { return false }
            let found = await LibraryModel.pictures(of: [id], in: river.library)
            return await store.copyText(of: LibraryEntry(item: item, snippet: "", picture: found[id]))
        case .copyImage(let file):
            return await store.copyImage(FileID(rawValue: file))
        case .saveLink(let link, let tags):
            return (try? await imports?.save(link, tags: tags)) == .saved
        }
    }

    func retryModel() {
        Task {
            await river.prepareModel()
        }
    }

    private func startObserving() {
        let library = river.library
        updatesTask = Task { [weak self] in
            await self?.syncUserTags()
            var isFirst = true
            for await _ in await library.updates() {
                if Task.isCancelled { break }
                if isFirst {
                    isFirst = false
                    continue
                }
                await self?.syncUserTags()
                self?.helper.notifyLibraryUpdated()
            }
        }
        observeModelState()
    }

    private func syncUserTags() async {
        guard let infos = try? await river.library.tagInfos() else { return }
        helper.setUserTags(infos.map(\.name))
    }

    private func observeModelState() {
        helper.setModelStatus(HelperModelStatus(river.model))
        modelTask?.cancel()
        modelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let current = self.river.model
                self.helper.setModelStatus(HelperModelStatus(current))
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.river.model
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
        }
    }
}
