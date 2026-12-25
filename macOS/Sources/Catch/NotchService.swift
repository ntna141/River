import Foundation
import Observation
import OSLog
import RiverHelperLink
import RiverLibrary
import RiverUI
import UniformTypeIdentifiers

@MainActor
final class NotchService {
    private let river: River
    private let helper: HelperBridge
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "NotchService")
    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    private var searchTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private var modelTask: Task<Void, Never>?

    init(river: River, helper: HelperBridge) {
        self.river = river
        self.helper = helper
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

    func search(requestID: UUID, query: String, limit: Int) {
        searchTask?.cancel()
        let library = river.library
        let isSearch = !query.allSatisfy(\.isWhitespace)
        searchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let found: [(Item, String)] = isSearch
                    ? try await library.searchText(query, limit: limit).map { ($0.item, $0.snippet) }
                    : try await library.items(limit: limit, previewOnly: true).map { ($0, "") }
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
                let hits = try await library.searchMeaning(query, limit: limit)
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
        let library = river.library
        let file = FileID(rawValue: fileID)
        Task { [weak self] in
            let encoded = try? await library.thumbnailData(of: file, maxSide: maxSide)
            self?.helper.sendNotchThumbnailResult(requestID: requestID, fileID: fileID, maxSide: maxSide, data: encoded?.data)
        }
    }

    func createNote(requestID: UUID, text: String) {
        let library = river.library
        Task { [weak self] in
            guard let self else { return }
            do {
                let id = try await library.add(text, kind: .note)
                let item = try await library.item(id)
                let state = try await library.state(of: id)
                let entry = LibraryEntry(item: item, snippet: "", picture: nil).helperEntry
                let detail = HelperItemDetail(
                    entry: entry,
                    text: state?.text ?? text,
                    version: state?.version,
                    pictures: [],
                    capturedText: "",
                    isGone: state == nil
                )
                self.helper.sendNotchItemDetail(requestID: requestID, detail: detail)
            } catch {
                self.logger.error("Notch create note failed: \(String(describing: error), privacy: .public)")
                self.helper.sendNotchItemDetail(requestID: requestID, detail: nil)
            }
        }
    }

    func loadItem(requestID: UUID, itemID: String) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task { [weak self] in
            guard let self else { return }
            do {
                let item = try await library.item(id)
                let fresh = await LibraryModel.pictures(of: [id], in: library)
                let picture = fresh[id] ?? nil
                self.pictures[id] = picture
                let entry = LibraryEntry(item: item, snippet: "", picture: picture)
                async let stateTask = try? await library.state(of: id)
                async let picturesTask = EditorPicture.pictures(of: id, in: library)
                let capturedText: String = if entry.kind.isCapture, entry.kind != .file {
                    await PreparedCapture.capturedText(for: entry, library: library)
                } else {
                    ""
                }
                let (state, loadedPictures) = await (stateTask, picturesTask)
                let detail = HelperItemDetail(
                    entry: entry.helperEntry,
                    text: state?.text ?? item.text,
                    version: state?.version,
                    pictures: loadedPictures.values.map(\.helperPicture),
                    capturedText: capturedText,
                    isGone: state == nil
                )
                self.helper.sendNotchItemDetail(requestID: requestID, detail: detail)
            } catch {
                self.logger.error("Notch load item failed: \(String(describing: error), privacy: .public)")
                self.helper.sendNotchItemDetail(requestID: requestID, detail: nil)
            }
        }
    }

    func saveNote(requestID: UUID, itemID: String, text: String, version: Data) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await library.save(text, of: id, basedOn: version)
                self.helper.sendNotchNoteSaved(requestID: requestID, itemID: itemID, text: saved.text, version: saved.version)
            } catch {
                self.logger.error("Notch save note failed: \(String(describing: error), privacy: .public)")
                self.helper.sendNotchNoteSaved(requestID: requestID, itemID: itemID, text: nil, version: nil)
            }
        }
    }

    func addPicture(requestID: UUID, itemID: String, path: String, type: String) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task { [weak self] in
            guard let self else { return }
            do {
                let encoded = EncodedCatch(file: URL(fileURLWithPath: path), type: UTType(type) ?? .heic)
                let name = try await library.addPicture(encoded, to: id)
                let picture = await EditorPicture.pictures(of: id, in: library)[name]
                self.helper.sendNotchPictureAdded(requestID: requestID, picture: picture?.helperPicture)
            } catch {
                self.logger.error("Notch add picture failed: \(String(describing: error), privacy: .public)")
                self.helper.sendNotchPictureAdded(requestID: requestID, picture: nil)
            }
        }
    }

    func togglePin(itemID: String) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task {
            guard let item = try? await library.item(id) else { return }
            if item.isPinned {
                try? await library.unpin(id)
            } else {
                try? await library.pin(id)
            }
        }
    }

    func movePin(itemID: String, afterID: String?, beforeID: String?) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        let previous = afterID.map(Item.ID.init(rawValue:))
        let next = beforeID.map(Item.ID.init(rawValue:))
        Task {
            try? await library.movePin(id, after: previous, before: next)
        }
    }

    func toggleTag(itemID: String, tag: String, add: Bool) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        let name = tag.precomposedStringWithCanonicalMapping
        guard !name.isEmpty else { return }
        Task {
            if add {
                try? await library.tag([id], name)
            } else {
                try? await library.untag([id], name)
            }
        }
    }

    func deleteItem(itemID: String) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task {
            try? await library.trash([id])
        }
    }

    func copyText(itemID: String) {
        let library = river.library
        let id = Item.ID(rawValue: itemID)
        Task {
            guard let item = try? await library.item(id) else { return }
            let fresh = await LibraryModel.pictures(of: [id], in: library)
            let entry = LibraryEntry(item: item, snippet: "", picture: fresh[id])
            let text: String
            if entry.kind.isCapture {
                let captured = await PreparedCapture.capturedText(for: entry, library: library)
                text = captured.isEmpty ? item.text : captured
            } else {
                text = item.text
            }
            if !text.isEmpty {
                Clipboard.copy(text)
            }
        }
    }

    func copyImage(fileID: String) {
        let library = river.library
        let file = FileID(rawValue: fileID)
        Task {
            if let image = try? await library.thumbnail(of: file, maxSide: 8192) {
                Clipboard.copy(image)
            }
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
        helper.setModelStatus(Self.status(from: river.model))
        modelTask?.cancel()
        modelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let current = self.river.model
                self.helper.setModelStatus(Self.status(from: current))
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

    private static func status(from state: River.ModelState) -> HelperModelStatus {
        switch state {
        case .ready: .ready
        case .idle, .loading: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }
}
