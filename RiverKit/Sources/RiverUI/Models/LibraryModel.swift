import Foundation
import Observation
import OSLog
import RiverLibrary

private let log = Logger(subsystem: "River", category: "LibraryModel")

@MainActor @Observable
public final class LibraryModel: ItemStore {
    public struct Request: Equatable, Sendable {
        public static let page = 120

        public var query = ""
        public var tag: String?
        public var origin: String?
        public var kind: Item.Kind?
        public var limit = Request.page

        var kinds: [Item.Kind] { LibraryTab(kind: kind).kinds }

        public var isSearch: Bool { !query.allSatisfy(\.isWhitespace) }

        public init(query: String = "", tag: String? = nil, origin: String? = nil, kind: Item.Kind? = nil, limit: Int = Request.page) {
            self.query = query
            self.tag = tag
            self.origin = origin
            self.kind = kind
            self.limit = limit
        }
    }

    public struct Filter: Equatable, Sendable {
        public var kind: Item.Kind?
        public var tag: String?
        public var origin: String?

        public init(kind: Item.Kind? = nil, tag: String? = nil, origin: String? = nil) {
            self.kind = kind
            self.tag = tag
            self.origin = origin
        }
    }

    public struct TagUndo: Equatable, Sendable {
        public let tag: String
        public let label: String
        public let change: AutoTagChange

        public init(tag: String, label: String, change: AutoTagChange) {
            self.tag = tag
            self.label = label
            self.change = change
        }
    }

    private static let maxHistory = 50

    public let library: Library
    public var request = Request()
    public private(set) var entries: [LibraryEntry] = []
    public private(set) var similar: [LibraryEntry] = []
    public private(set) var tabs: [String] = []
    public private(set) var tagInfos: [String: TagInfo] = [:]
    public private(set) var autoTaggingTag: String?
    public private(set) var refreshableTag: String?
    public private(set) var tagUndo: TagUndo?
    public private(set) var backHistory: [Filter] = []
    public private(set) var forwardHistory: [Filter] = []
    private var created: Set<String> = []
    public private(set) var failure: String?
    public private(set) var isLoaded = false
    public var isEmpty: Bool { isLoaded && failure == nil && !request.isSearch && entries.isEmpty }
    public private(set) var isSearchingMeaning = false
    private struct EntryKey: Equatable, Sendable {
        let item: Item
        let snippet: String
        let picture: LibraryEntry.Picture?
        let captured: String?
        let match: FileMatch?
        let fileName: String?
    }

    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    private var entryCache: [Item.ID: (key: EntryKey, entry: LibraryEntry)] = [:]
    private var loadedLimit = Request.page
    private var lastLoadedItem: Item?
    private var hasMorePages = false
    private var loadMoreTask: Task<Void, Never>?
    private var loadMoreRequest: Request?
    private var isHoldingUpdates = false
    private var pendingEntries: [LibraryEntry]?
    private var pendingTabs: [String]?
    private var pendingTagInfos: [String: TagInfo]?
    private var releaseTask: Task<Void, Never>?
    private var autoTagTask: Task<Void, Never>?
    private var undoDismissTask: Task<Void, Never>?
    private var isUndoHovered = false
    private var similarRequest: Request?
    private var isMeaningStale = false
    private var textMatches: Set<Item.ID> = []

    public init(library: Library) {
        self.library = library
    }

    public func holdUpdates() {
        releaseTask?.cancel()
        releaseTask = nil
        isHoldingUpdates = true
    }

    public func releaseUpdates(after delay: Duration = .zero) {
        releaseTask?.cancel()
        if delay == .zero {
            releaseTask = nil
            flushHeldUpdates()
            return
        }
        releaseTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            releaseTask = nil
            flushHeldUpdates()
        }
    }

    private func flushHeldUpdates() {
        isHoldingUpdates = false
        if let pendingEntries {
            entries = pendingEntries
            self.pendingEntries = nil
        }
        if let pendingTabs {
            tabs = pendingTabs
            self.pendingTabs = nil
        }
        if let pendingTagInfos {
            tagInfos = pendingTagInfos
            self.pendingTagInfos = nil
        }
    }

    public var canUndoTag: Bool {
        if let tagUndo, request.tag == tagUndo.tag {
            true
        } else {
            false
        }
    }

    public func tagInfo(_ tag: String) -> TagInfo {
        tagInfos[tag] ?? TagInfo(name: tag, autoCount: 0)
    }

    public func clearTagUndo() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        isUndoHovered = false
        tagUndo = nil
    }

    public func setUndoHovered(_ hovered: Bool) {
        isUndoHovered = hovered
        if hovered {
            undoDismissTask?.cancel()
            undoDismissTask = nil
        } else if tagUndo != nil {
            scheduleUndoDismiss(after: .seconds(10))
        }
    }

    private func pruneTagState() {
        if let tagUndo, request.tag != tagUndo.tag {
            clearTagUndo()
        }
        if let refreshableTag, request.tag != refreshableTag {
            self.refreshableTag = nil
        }
    }

    private func scheduleUndoDismiss(after delay: Duration = .seconds(10)) {
        undoDismissTask?.cancel()
        guard !isUndoHovered else { return }
        undoDismissTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            undoDismissTask = nil
            if !isUndoHovered {
                tagUndo = nil
            }
        }
    }

    public func search(_ query: String) {
        releaseUpdates()
        resetPagination()
        request.query = query
        request.limit = Request.page
    }

    public var currentFilter: Filter {
        Filter(kind: request.kind, tag: request.tag, origin: request.origin)
    }

    public var canGoBackFilter: Bool {
        backHistory.contains(where: isValidFilter)
    }

    public var canGoForwardFilter: Bool {
        forwardHistory.contains(where: isValidFilter)
    }

    public var backFilterLabel: String? {
        backHistory.last(where: isValidFilter).map(label(for:))
    }

    public var forwardFilterLabel: String? {
        forwardHistory.last(where: isValidFilter).map(label(for:))
    }

    private func isValidFilter(_ filter: Filter) -> Bool {
        filter.tag.map(created.contains) ?? true
    }

    private func label(for filter: Filter) -> String {
        if let tag = filter.tag {
            return "#\(tag)"
        }
        if let origin = filter.origin {
            return origin
        }
        return LibraryTab(kind: filter.kind).rawValue
    }

    public func navigate(kind: Item.Kind?, tag: String?) {
        let next: Filter
        if let tag {
            let isTag = created.contains(tag)
            next = Filter(kind: kind, tag: isTag ? tag : nil, origin: isTag ? nil : tag)
        } else {
            next = Filter(kind: kind, tag: nil, origin: nil)
        }
        navigate(to: next)
    }

    public func togglePick(_ name: String) {
        let next = name == picked && request.kind == nil ? nil : name
        navigate(kind: nil, tag: next)
    }

    public func navigate(to filter: Filter) {
        let previous = currentFilter
        guard filter != previous else { return }
        releaseUpdates()
        pushBack(previous)
        forwardHistory.removeAll()
        apply(filter)
    }

    @discardableResult
    public func goBackFilter() -> Bool {
        while let target = backHistory.popLast() {
            guard isValidFilter(target), target != currentFilter else { continue }
            releaseUpdates()
            forwardHistory.append(currentFilter)
            apply(target)
            return true
        }
        return false
    }

    @discardableResult
    public func goForwardFilter() -> Bool {
        while let target = forwardHistory.popLast() {
            guard isValidFilter(target), target != currentFilter else { continue }
            releaseUpdates()
            pushBack(currentFilter)
            apply(target)
            return true
        }
        return false
    }

    private func pushBack(_ filter: Filter) {
        if backHistory.last != filter {
            backHistory.append(filter)
            if backHistory.count > Self.maxHistory {
                backHistory.removeFirst(backHistory.count - Self.maxHistory)
            }
        }
    }

    private func apply(_ filter: Filter) {
        resetPagination()
        request.kind = filter.kind
        request.tag = filter.tag
        request.origin = filter.origin
        request.limit = Request.page
        pruneTagState()
    }

    private func resetPagination() {
        loadMoreTask?.cancel()
        loadMoreTask = nil
        loadMoreRequest = nil
        loadedLimit = Request.page
        lastLoadedItem = nil
        hasMorePages = false
    }

    private func cleanHistory() {
        backHistory = collapse(backHistory)
        forwardHistory = collapse(forwardHistory)
        while backHistory.last == currentFilter {
            backHistory.removeLast()
        }
        while forwardHistory.last == currentFilter {
            forwardHistory.removeLast()
        }
    }

    private func collapse(_ list: [Filter]) -> [Filter] {
        var result: [Filter] = []
        for entry in list where result.last != entry {
            result.append(entry)
        }
        return result
    }

    public func show(_ kind: Item.Kind?) {
        navigate(to: Filter(kind: kind, tag: request.tag, origin: request.origin))
    }

    public var picked: String? {
        request.tag ?? request.origin
    }

    public func pick(_ name: String?) {
        let next = name == picked ? nil : name
        let isTag = next.map(created.contains) ?? false
        navigate(to: Filter(kind: request.kind, tag: isTag ? next : nil, origin: isTag ? nil : next))
    }

    public func add(_ tag: String) {
        let name = tag.precomposedStringWithCanonicalMapping
        guard !name.isEmpty else { return }
        releaseUpdates()
        if !tabs.contains(name) {
            tabs.insert(name, at: 0)
        }
        created.insert(name)
        if tagInfos[name] == nil {
            tagInfos[name] = TagInfo(name: name, autoCount: 0)
        }
        clearTagUndo()
        refreshableTag = nil
        Task {
            do {
                try await library.createTag(name)
            } catch {
                log.error("could not make the tag \(name, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            navigate(to: Filter(kind: nil, tag: name, origin: nil))
        }
    }

    public func rename(_ tag: String, to name: String) {
        let name = name.precomposedStringWithCanonicalMapping
        guard !name.isEmpty, name != tag else { return }
        releaseUpdates()
        autoTagTask?.cancel()
        autoTaggingTag = nil
        clearTagUndo()
        refreshableTag = nil
        if let place = tabs.firstIndex(of: tag) {
            if tabs.contains(name) {
                tabs.remove(at: place)
            } else {
                tabs[place] = name
            }
        }
        created.remove(tag)
        created.insert(name)
        if let old = tagInfos.removeValue(forKey: tag), tagInfos[name] == nil {
            tagInfos[name] = TagInfo(name: name, autoCount: old.autoCount)
        }
        backHistory = backHistory.map { $0.tag == tag ? Filter(kind: $0.kind, tag: name, origin: $0.origin) : $0 }
        forwardHistory = forwardHistory.map { $0.tag == tag ? Filter(kind: $0.kind, tag: name, origin: $0.origin) : $0 }
        Task {
            do {
                let outcome = try await library.renameTag(tag, to: name)
                switch outcome {
                case .renamed(let next, let autoCount):
                    apply(Filter(kind: nil, tag: next, origin: nil))
                    cleanHistory()
                    if autoCount > 0 {
                        refreshableTag = next
                    }
                case .merged(let next):
                    apply(Filter(kind: nil, tag: next, origin: nil))
                    cleanHistory()
                case .unchanged:
                    break
                }
            } catch {
                log.error("could not rename the tag \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
                if request.tag == tag {
                    apply(Filter(kind: request.kind, tag: name, origin: nil))
                    cleanHistory()
                }
            }
        }
    }

    public func remove(_ tag: String) {
        releaseUpdates()
        if autoTaggingTag == tag {
            autoTagTask?.cancel()
            autoTaggingTag = nil
        }
        if tagUndo?.tag == tag {
            clearTagUndo()
        }
        if refreshableTag == tag {
            refreshableTag = nil
        }
        tabs.removeAll { $0 == tag }
        created.remove(tag)
        tagInfos.removeValue(forKey: tag)
        backHistory.removeAll { $0.tag == tag }
        forwardHistory.removeAll { $0.tag == tag }
        cleanHistory()
        Task {
            do {
                try await library.deleteTag(tag)
            } catch {
                log.error("could not remove the tag \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            if request.tag == tag {
                apply(Filter(kind: request.kind, tag: nil, origin: request.origin))
                cleanHistory()
            }
        }
    }

    public func moveTag(_ tag: String, after previous: String?, before next: String?) async -> Bool {
        let shown = tabs
        if let from = tabs.firstIndex(of: tag) {
            var moved = tabs
            moved.remove(at: from)
            let place = next.flatMap { moved.firstIndex(of: $0) }
                ?? previous.flatMap { moved.firstIndex(of: $0).map { $0 + 1 } }
                ?? moved.prefix { created.contains($0) }.count
            moved.insert(tag, at: place)
            tabs = moved
        }
        do {
            try await library.moveTag(tag, after: previous, before: next)
            return true
        } catch {
            log.error("could not move the tag \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            tabs = shown
            return false
        }
    }

    public func autoTag(_ tag: String) {
        runAutoTag(tag, refresh: false)
    }

    public func refreshAutoTag(_ tag: String) {
        runAutoTag(tag, refresh: true)
    }

    private func runAutoTag(_ tag: String, refresh: Bool) {
        autoTagTask?.cancel()
        clearTagUndo()
        if refreshableTag == tag {
            refreshableTag = nil
        }
        navigate(to: Filter(kind: nil, tag: tag, origin: nil))
        autoTaggingTag = tag
        autoTagTask = Task {
            defer {
                if autoTaggingTag == tag {
                    autoTaggingTag = nil
                }
            }
            do {
                let change = try await library.autoTagExisting(tag, refresh: refresh)
                guard !Task.isCancelled, request.tag == tag else { return }
                if refresh {
                    if !change.isEmpty {
                        let detail = change.added.isEmpty ? "−\(change.removed.count)" : "+\(change.added.count)"
                        tagUndo = TagUndo(tag: tag, label: "Undo refresh (\(detail))", change: change)
                        scheduleUndoDismiss(after: .seconds(10))
                    }
                } else if !change.added.isEmpty {
                    tagUndo = TagUndo(
                        tag: tag,
                        label: "Undo (+\(change.added.count))",
                        change: change
                    )
                    scheduleUndoDismiss(after: .seconds(10))
                }
            } catch {
                guard !Task.isCancelled else { return }
                let action = refresh ? "refresh auto-tag on" : "auto-tag"
                log.error("could not \(action, privacy: .public) \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }

    public func removeAutoTags(from tag: String) {
        autoTagTask?.cancel()
        autoTaggingTag = nil
        clearTagUndo()
        autoTagTask = Task {
            do {
                let removed = try await library.removeAutoTags(from: tag)
                guard !Task.isCancelled else { return }
                if !removed.isEmpty, request.tag == tag {
                    tagUndo = TagUndo(
                        tag: tag,
                        label: "Undo (−\(removed.count))",
                        change: AutoTagChange(removed: removed)
                    )
                    scheduleUndoDismiss(after: .seconds(10))
                }
            } catch {
                log.error("could not remove auto-tags from \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }

    public func undoTagAction() {
        guard let undo = tagUndo else { return }
        clearTagUndo()
        Task {
            do {
                try await library.undoAutoTag(undo.change, for: undo.tag)
            } catch {
                log.error("could not undo auto-tag on \(undo.tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }

    public func loadMore() {
        if request.isSearch {
            if entries.count == request.limit {
                request.limit += Request.page
            }
            return
        }
        guard hasMorePages, loadMoreTask == nil, let cursor = lastLoadedItem else { return }
        let snapshot = request
        loadMoreRequest = snapshot
        loadMoreTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.loadMoreRequest == snapshot {
                    self.loadMoreTask = nil
                    self.loadMoreRequest = nil
                }
            }
            await self.appendPage(after: cursor, for: snapshot)
        }
    }

    public func delete(_ ids: Set<Item.ID>) async -> Bool {
        guard !ids.isEmpty else { return true }
        do {
            try await library.trash(Array(ids))
            entries.removeAll { ids.contains($0.id) }
            similar.removeAll { ids.contains($0.id) }
            return true
        } catch {
            log.error("could not delete \(ids.count) items: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func restore(_ ids: Set<Item.ID>) async -> Bool {
        do {
            try await library.restore(Array(ids))
            return true
        } catch {
            log.error("could not restore \(ids.count) items: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func tag(_ ids: Set<Item.ID>, with tag: String) async -> Bool {
        let name = tag.precomposedStringWithCanonicalMapping
        guard !ids.isEmpty, !name.isEmpty else { return false }
        do {
            try await library.tag(Array(ids), name)
            if !created.contains(name) {
                created.insert(name)
                if !tabs.contains(name) {
                    tabs.insert(name, at: 0)
                }
            }
            return true
        } catch {
            log.error("could not tag \(ids.count) items with \(name, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func untag(_ ids: Set<Item.ID>, from tag: String) async -> Bool {
        let name = tag.precomposedStringWithCanonicalMapping
        guard !ids.isEmpty, !name.isEmpty else { return false }
        do {
            try await library.untag(Array(ids), name)
            return true
        } catch {
            log.error("could not untag \(ids.count) items from \(name, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func setPinned(_ isPinned: Bool, _ id: Item.ID) async -> Bool {
        do {
            if isPinned {
                try await library.pin(id)
            } else {
                try await library.unpin(id)
            }
            return true
        } catch {
            log.error("could not change the pin of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func movePin(_ id: Item.ID, after previous: Item.ID?, before next: Item.ID?) async -> Bool {
        let shown = entries
        entries = entries.movingPin(id, after: previous, before: next)
        do {
            try await library.movePin(id, after: previous, before: next)
            return true
        } catch {
            log.error("could not move the pin of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            entries = shown
            return false
        }
    }

    public func copyText(of entry: LibraryEntry) async -> Bool {
        var text = entry.kind.isCapture ? await PreparedCapture.capturedText(for: entry, library: library) : ""
        if text.isEmpty {
            text = (try? await library.item(entry.id).text) ?? ""
        }
        guard !text.isEmpty else { return false }
        Clipboard.copy(text)
        return true
    }

    public func copyImage(_ file: FileID) async -> Bool {
        guard let image = try? await library.thumbnail(of: file, maxSide: 8192) else { return false }
        Clipboard.copy(image)
        return true
    }

    public func note(from file: FileID, of entry: LibraryEntry) async throws -> LibraryEntry {
        do {
            return try await library.makeNote(from: file)
        } catch {
            log.error("could not make a note from \(entry.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    public func newNote(tagged tag: String?) async throws -> LibraryEntry {
        do {
            let added = try await library.add(tags: tag.map { [$0] } ?? [], kind: .note)
            return LibraryEntry(item: try await library.item(added), snippet: "", picture: nil)
        } catch {
            log.error("could not make a new note: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    public static let meaningDelay = Duration.milliseconds(250)
    public static let meaningMinimumLength = 2

    public func watch(_ request: Request) async {
        var meaningTask: Task<Void, Never>?
        defer { meaningTask?.cancel() }
        resetPagination()
        loadedLimit = max(request.limit, Request.page)
        if !request.isSearch {
            clearSimilar()
        }
        for await _ in await library.updates() {
            if Task.isCancelled { break }
            guard let base = await load(request, limit: max(request.limit, loadedLimit)) else {
                if !Task.isCancelled, meaningTask == nil { isSearchingMeaning = false }
                continue
            }
            guard request.isSearch else {
                clearSimilar()
                continue
            }
            let trimmed = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasEmbedder = await library.embedder != nil
            if Task.isCancelled { break }
            guard trimmed.count >= Self.meaningMinimumLength, hasEmbedder else {
                clearSimilar()
                continue
            }
            var wanted = request
            wanted.limit = Request.page
            if similarRequest != wanted {
                similarRequest = wanted
                similar = []
                isSearchingMeaning = true
            }
            textMatches = Set(base.map(\.0.id))
            isMeaningStale = true
            guard meaningTask == nil else { continue }
            meaningTask = Task {
                while isMeaningStale, !Task.isCancelled {
                    isMeaningStale = false
                    try? await Task.sleep(for: Self.meaningDelay)
                    guard !Task.isCancelled else { return }
                    await loadSimilar(for: request, excluding: textMatches)
                    guard !Task.isCancelled else { return }
                    isSearchingMeaning = false
                }
                meaningTask = nil
            }
        }
    }

    private func clearSimilar() {
        similarRequest = nil
        similar = []
        isSearchingMeaning = false
    }

    private func load(_ request: Request, limit: Int) async -> [(Item, String)]? {
        do {
            let hits = request.isSearch
                ? try await library.searchText(
                    request.query, limit: limit, tagged: request.tag, kinds: request.kinds, origin: request.origin
                ) : []
            let found = request.isSearch
                ? hits.map { ($0.item, $0.snippet) }
                : try await library.items(
                    limit: limit, tagged: request.tag, kinds: request.kinds, origin: request.origin, previewOnly: true
                ).map { ($0, "") }
            let fresh = await pictures.refreshed(for: found.map(\.0), in: library)
            let infos = try await library.tagInfos()
            guard !Task.isCancelled else { return nil }
            pictures.apply(fresh)
            let nextEntries = await buildEntries(found, matches: Self.matches(of: hits, for: request.query))
            guard !Task.isCancelled else { return nil }
            let made = infos.map(\.name)
            let nextInfos = Dictionary(uniqueKeysWithValues: infos.map { ($0.name, $0) })
            created = Set(made)
            var top = made
            if let picked = request.tag ?? request.origin, !top.contains(picked) {
                top.append(picked)
            }
            lastLoadedItem = request.isSearch ? nil : found.last?.0
            hasMorePages = !request.isSearch && found.count >= limit
            if isHoldingUpdates {
                pendingEntries = nextEntries
                pendingTabs = top
                pendingTagInfos = nextInfos
            } else {
                entries = nextEntries
                tabs = top
                tagInfos = nextInfos
            }
            failure = nil
            isLoaded = true
            return found
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return nil }
            failure = error.localizedDescription
            return nil
        }
    }

    private func appendPage(after cursor: Item, for snapshot: Request) async {
        do {
            let more = try await library.items(
                before: cursor, limit: Request.page, tagged: snapshot.tag, kinds: snapshot.kinds, origin: snapshot.origin,
                previewOnly: true
            ).map { ($0, "") }
            guard !Task.isCancelled, snapshot == request else { return }
            guard !more.isEmpty else {
                hasMorePages = false
                return
            }
            let fresh = await pictures.refreshed(for: more.map(\.0), in: library)
            guard !Task.isCancelled, snapshot == request else { return }
            pictures.apply(fresh)
            let built = await buildEntries(more)
            guard !Task.isCancelled, snapshot == request else { return }
            loadedLimit = max(loadedLimit, request.limit) + Request.page
            lastLoadedItem = more.last?.0
            hasMorePages = more.count >= Request.page
            let existing = Set(entries.map(\.id))
            let added = built.filter { !existing.contains($0.id) }
            if !added.isEmpty {
                entries.append(contentsOf: added)
            }
            if var pending = pendingEntries {
                let pendingIDs = Set(pending.map(\.id))
                pending.append(contentsOf: built.filter { !pendingIDs.contains($0.id) })
                pendingEntries = pending
            }
        } catch {
            log.error("could not load more items: \(String(describing: error), privacy: .public)")
        }
    }

    private func loadSimilar(for request: Request, excluding seen: Set<Item.ID>) async {
        do {
            let hits = try await library.searchMeaning(
                request.query, limit: request.limit, tagged: request.tag, kinds: request.kinds, origin: request.origin
            )
            guard !Task.isCancelled else { return }
            let extra = hits.filter { !seen.contains($0.id) }.map { ($0.item, $0.snippet) }
            guard !extra.isEmpty else {
                similar = []
                return
            }
            let fresh = await pictures.refreshed(for: extra.map(\.0), in: library)
            guard !Task.isCancelled else { return }
            pictures.apply(fresh)
            similar = await buildEntries(extra, matches: Self.matches(of: hits, for: request.query))
        } catch {
            log.error("could not search by meaning: \(String(describing: error), privacy: .public)")
        }
    }

    public var userTags: [String] {
        tabs.filter { created.contains($0) }
    }

    public func isSource(_ tag: String) -> Bool {
        !created.contains(tag)
    }

    public static func capturedPreviews(
        for found: [(Item, String)], pictures: [Item.ID: LibraryEntry.Picture], in library: Library
    ) async -> [Item.ID: String] {
        let ids = found.compactMap { item, snippet in
            item.kind == .link && pictures[item.id] == nil && snippet.isEmpty ? item.id : nil
        }
        return (try? await library.capturedPreviews(of: ids)) ?? [:]
    }

    private static func matches(of hits: [SearchHit], for query: String) -> [Item.ID: FileMatch] {
        Dictionary(
            hits.compactMap { hit in hit.page.map { (hit.id, FileMatch(page: $0, query: query)) } }, uniquingKeysWith: { first, _ in first }
        )
    }

    private func buildEntries(_ found: [(Item, String)], matches: [Item.ID: FileMatch] = [:]) async -> [LibraryEntry] {
        let previews = await Self.capturedPreviews(for: found, pictures: pictures, in: library)
        let names = (try? await library.fileNames(of: found.compactMap { $0.0.kind == .file ? $0.0.id : nil })) ?? [:]
        var result = Array<LibraryEntry?>(repeating: nil, count: found.count)
        var missing: [(Int, EntryKey)] = []
        for (index, pair) in found.enumerated() {
            let (item, snippet) = pair
            let key = EntryKey(
                item: item, snippet: snippet, picture: pictures[item.id], captured: previews[item.id], match: matches[item.id],
                fileName: names[item.id]
            )
            if let cached = entryCache[item.id], cached.key == key {
                result[index] = cached.entry
            } else {
                missing.append((index, key))
            }
        }
        if !missing.isEmpty {
            let built = await Self.makeEntries(missing)
            for (index, key, entry) in built {
                result[index] = entry
                entryCache[key.item.id] = (key, entry)
            }
        }
        return result.compactMap { $0 }
    }

    @concurrent
    private static func makeEntries(_ items: [(Int, EntryKey)]) async -> [(Int, EntryKey, LibraryEntry)] {
        items.map { index, key in
            let entry = LibraryEntry(
                item: key.item, snippet: key.snippet, picture: key.picture, captured: key.captured, match: key.match, fileName: key.fileName
            )
            return (index, key, entry)
        }
    }

    @concurrent
    public static func pictures(of items: [Item.ID], in library: Library) async -> [Item.ID: LibraryEntry.Picture] {
        guard !items.isEmpty else { return [:] }
        let images = (try? await library.primaryImages(of: items)) ?? [:]
        return images.mapValues { file in
            let size = file.imageShape()?.size
            return LibraryEntry.Picture(file: file.id, aspect: size.map { $0.width / $0.height })
        }
    }
}

extension [Item.ID: LibraryEntry.Picture] {
    public func refreshed(for items: [Item], in library: Library) async -> [Item.ID: LibraryEntry.Picture?] {
        let stale = items.filter { item in
            self[item.id]?.aspect == nil || item.kind == .note || item.kind == .doc
        }.map(\.id)
        guard !stale.isEmpty else { return [:] }
        let found = await LibraryModel.pictures(of: stale, in: library)
        return Dictionary<Item.ID, LibraryEntry.Picture?>(uniqueKeysWithValues: Set(stale).map { ($0, found[$0]) })
    }

    public mutating func apply(_ fresh: [Item.ID: LibraryEntry.Picture?]) {
        for (id, picture) in fresh {
            self[id] = picture
        }
    }
}
