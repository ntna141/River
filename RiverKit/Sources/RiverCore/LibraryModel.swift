import Foundation
import Observation
import OSLog
import RiverKit

private let log = Logger(subsystem: "River", category: "LibraryModel")

public struct LibraryEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case text, screen, link

        public var isCapture: Bool { self == .screen || self == .link }
    }

    public struct Picture: Equatable, Sendable {
        public let file: FileID
        public let aspect: Double?

        public init(file: FileID, aspect: Double?) {
            self.file = file
            self.aspect = aspect
        }
    }

    public let id: Item.ID
    public let link: URL?
    public let from: String
    public let day: String
    public let app: String?
    public let appID: String?
    public let picture: Picture?
    public let kind: Kind
    public let title: String
    public let excerpt: String
    public let tags: [String]
    public let isSnippet: Bool
    public let topics: [String]
    public let isPinned: Bool

    public var hasPreview: Bool { kind.isCapture && picture != nil }
    public var isTall: Bool { hasPreview && (picture?.aspect ?? 1.5) < 0.8 }

    public init(
        id: Item.ID,
        link: URL?,
        from: String,
        day: String,
        app: String?,
        appID: String?,
        picture: Picture?,
        kind: Kind,
        title: String,
        excerpt: String,
        tags: [String],
        isSnippet: Bool,
        topics: [String],
        isPinned: Bool
    ) {
        self.id = id
        self.link = link
        self.from = from
        self.day = day
        self.app = app
        self.appID = appID
        self.picture = picture
        self.kind = kind
        self.title = title
        self.excerpt = excerpt
        self.tags = tags
        self.isSnippet = isSnippet
        self.topics = topics
        self.isPinned = isPinned
    }

    public init(item: Item, snippet: String, picture: Picture?, captured: String? = nil) {
        id = item.id
        link = item.link
        isPinned = item.isPinned
        let day = item.createdAt.formatted(
            Calendar.current.isDateInToday(item.createdAt) ? .dateTime.hour().minute() : .dateTime.day().month()
        )
        from = item.sourceName.map { "\($0)  ·  \(day)" } ?? day
        self.day = day
        if case .app(let name, let bundleID, _, _) = item.source, !name.isEmpty {
            app = name
            appID = bundleID
        } else {
            app = nil
            appID = nil
        }
        self.picture = picture
        let note = Titled(String(item.text.prefix(Item.previewLength)))
        kind = switch item.kind {
        case .note, .doc: .text
        case .link: .link
        case .picture where picture != nil: .screen
        default: note.body.isEmpty && picture != nil ? .screen : .text
        }
        isSnippet = !snippet.isEmpty

        let heading = Plain.text(note.title)
        if !heading.isEmpty {
            title = heading
        } else if case .app(_, _, let window?, _) = item.source, !window.isEmpty {
            title = window
        } else if kind == .link {
            title = item.sourceName ?? "Link"
        } else if kind == .screen {
            title = item.sourceName ?? "Screenshot"
        } else {
            title = "Untitled"
        }
        let needsText = kind == .link && picture == nil && snippet.isEmpty
        var preview = ""
        if needsText, let captured {
            preview = Plain.text(Titled(captured).body)
        }
        if preview.isEmpty {
            preview = Plain.text(snippet.isEmpty ? note.body : snippet)
        }
        if needsText, preview.isEmpty, let site = link.flatMap(Self.site(of:)), site != title {
            preview = site
        }
        excerpt = String(preview.prefix(400))

        topics = item.tags.filter { $0 != item.origin }.sorted()
        tags = (item.origin.map { [$0] } ?? []) + topics
    }

    public var site: String? {
        link.flatMap(Self.site(of:))
    }

    private static func site(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}

public enum Plain {
    public static func text(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: true).compactMap { rawLine -> String? in
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("![") || line.hasPrefix("```") || line.allSatisfy({ "-*_=".contains($0) }) {
                return nil
            }
            line = String(line.drop { $0 == "#" || $0 == ">" || $0 == " " })
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line.removeFirst(2)
            }
            guard !line.isEmpty else { return nil }
            let needsMarkdown = line.utf8.contains { byte in
                switch byte {
                case 42, 60, 91, 92, 95, 96, 126: true
                default: false
                }
            }
            guard needsMarkdown else { return line }
            let shown = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                .map { String($0.characters) } ?? line
            return shown.isEmpty ? nil : shown
        }
        .joined(separator: " ")
    }
}

public enum TagNames {
    public static func draft(_ raw: String) -> String {
        raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }

    public static func ordered(_ tags: [String], picked: String?, keepingLeading: Bool = false) -> [String] {
        let start = keepingLeading ? 1 : 0
        guard let picked, let index = tags.firstIndex(of: picked), index > start else { return tags }
        var ordered = tags
        ordered.remove(at: index)
        ordered.insert(picked, at: start)
        return ordered
    }

    public static func matching(_ tags: [String], for raw: String) -> [String] {
        let term = draft(raw)
        guard !term.isEmpty else { return tags }
        let queryWords = term.split(separator: "-").map(String.init)
        var scored: [(tag: String, rank: Int, index: Int)] = []
        scored.reserveCapacity(tags.count)
        for (index, tag) in tags.enumerated() {
            if let rank = matchRank(tag: tag, term: term, queryWords: queryWords) {
                scored.append((tag, rank, index))
            }
        }
        scored.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.index < $1.index
        }
        return scored.map(\.tag)
    }

    private static func matchRank(tag: String, term: String, queryWords: [String]) -> Int? {
        if tag == term { return 0 }
        if tag.hasPrefix(term) { return 1 }
        let tagWords = tag.split(separator: "-").map(String.init)
        if tagWords.contains(where: { $0.hasPrefix(term) }) { return 2 }
        if tag.contains(term) { return 3 }
        if queryWords.count > 1, queryWords.allSatisfy({ word in
            tagWords.contains { $0.contains(word) }
        }) {
            return 4
        }
        let meaningful = queryWords.filter { $0.count >= 2 }
        if !meaningful.isEmpty, meaningful.contains(where: { word in
            tagWords.contains { $0.hasPrefix(word) }
        }) {
            return 5
        }
        if term.count >= 4 {
            let limit = term.count >= 7 ? 2 : 1
            if tag.count >= 4, editDistance(term, tag, limit: limit) <= limit { return 6 }
            if tagWords.contains(where: { $0.count >= 4 && abs($0.count - term.count) <= limit && editDistance(term, $0, limit: limit) <= limit }) {
                return 6
            }
        }
        return nil
    }

    private static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        let m = lhs.count
        let n = rhs.count
        if abs(m - n) > limit { return limit + 1 }
        if m == 0 { return n }
        if n == 0 { return m }
        var matrix = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { matrix[i][0] = i }
        for j in 0...n { matrix[0][j] = j }
        for i in 1...m {
            var rowMin = Int.max
            for j in 1...n {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                var value = min(
                    matrix[i - 1][j] + 1,
                    matrix[i][j - 1] + 1,
                    matrix[i - 1][j - 1] + cost
                )
                if i > 1, j > 1, lhs[i - 1] == rhs[j - 2], lhs[i - 2] == rhs[j - 1] {
                    value = min(value, matrix[i - 2][j - 2] + 1)
                }
                matrix[i][j] = value
                if value < rowMin { rowMin = value }
            }
            if rowMin > limit { return limit + 1 }
        }
        return matrix[m][n]
    }
}

@MainActor @Observable
public final class LibraryModel {
    public struct Request: Equatable, Sendable {
        public static let page = 120

        public var query = ""
        public var tag: String?
        public var origin: String?
        public var kind: Item.Kind?
        public var limit = Request.page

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
    public private(set) var isSearchingMeaning = false
    private struct EntryKey: Equatable, Sendable {
        let item: Item
        let snippet: String
        let picture: LibraryEntry.Picture?
        let captured: String?
    }

    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    private var checkedPictures: Set<Item.ID> = []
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
        switch filter.kind {
        case nil: return "Library"
        case .note: return "Notes"
        case .doc: return "Docs"
        case .picture: return "Screens"
        case .link: return "Links"
        }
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

    public func delete(_ entry: LibraryEntry) async -> Bool {
        do {
            try await library.delete(entry.id)
            entries.removeAll { $0.id == entry.id }
            similar.removeAll { $0.id == entry.id }
            return true
        } catch {
            log.error("could not delete \(entry.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func delete(_ ids: Set<Item.ID>) async -> Bool {
        guard !ids.isEmpty else { return true }
        do {
            try await library.delete(Array(ids))
            entries.removeAll { ids.contains($0.id) }
            similar.removeAll { ids.contains($0.id) }
            return true
        } catch {
            log.error("could not delete \(ids.count) items: \(String(describing: error), privacy: .public)")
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

    public func setPinned(_ isPinned: Bool, _ entry: LibraryEntry) async -> Bool {
        do {
            if isPinned {
                try await library.pin(entry.id)
            } else {
                try await library.unpin(entry.id)
            }
            return true
        } catch {
            log.error("could not change the pin of \(entry.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) async -> Bool {
        let shown = entries
        if let from = entries.firstIndex(where: { $0.id == entry.id }) {
            var moved = entries
            moved.remove(at: from)
            let place = next.flatMap { next in moved.firstIndex { $0.id == next.id } }
                ?? previous.flatMap { previous in moved.firstIndex { $0.id == previous.id }.map { $0 + 1 } }
                ?? moved.prefix { $0.isPinned }.count
            moved.insert(entry, at: place)
            entries = moved
        }
        do {
            try await library.movePin(entry.id, after: previous?.id, before: next?.id)
            return true
        } catch {
            log.error("could not move the pin of \(entry.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            entries = shown
            return false
        }
    }

    public func note(from file: FileID, of entry: LibraryEntry) async throws -> LibraryEntry {
        do {
            let added = try await library.note(from: file)
            return LibraryEntry(item: try await library.item(added), snippet: "", picture: nil)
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
            similar = []
            isSearchingMeaning = false
        }
        for await _ in await library.updates() {
            if Task.isCancelled { break }
            meaningTask?.cancel()
            guard let base = await load(request, limit: max(request.limit, loadedLimit)) else { continue }
            guard request.isSearch else {
                similar = []
                isSearchingMeaning = false
                continue
            }
            let trimmed = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= Self.meaningMinimumLength, await library.embedder != nil else {
                similar = []
                isSearchingMeaning = false
                continue
            }
            similar = []
            isSearchingMeaning = true
            meaningTask = Task {
                defer {
                    if !Task.isCancelled { isSearchingMeaning = false }
                }
                try? await Task.sleep(for: Self.meaningDelay)
                guard !Task.isCancelled else { return }
                await loadSimilar(for: request, excluding: Set(base.map(\.0.id)))
            }
        }
    }

    private func load(_ request: Request, limit: Int) async -> [(Item, String)]? {
        do {
            let found = request.isSearch
                ? try await library.searchText(
                    request.query, limit: limit, tagged: request.tag, kind: request.kind, origin: request.origin
                ).map { ($0.item, $0.snippet) }
                : try await library.items(
                    limit: limit, tagged: request.tag, kind: request.kind, origin: request.origin, previewOnly: true
                ).map { ($0, "") }
            let unchecked = found.map(\.0.id).filter { !checkedPictures.contains($0) || (pictures[$0] != nil && pictures[$0]?.aspect == nil) }
            let fresh = unchecked.isEmpty ? [:] : await Self.pictures(of: unchecked, in: library)
            let infos = try await library.tagInfos()
            guard !Task.isCancelled else { return nil }
            for id in unchecked {
                checkedPictures.insert(id)
            }
            pictures.merge(fresh) { _, new in new }
            let nextEntries = await buildEntries(found)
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
                before: cursor, limit: Request.page, tagged: snapshot.tag, kind: snapshot.kind, origin: snapshot.origin,
                previewOnly: true
            ).map { ($0, "") }
            guard !Task.isCancelled, snapshot == request else { return }
            guard !more.isEmpty else {
                hasMorePages = false
                return
            }
            let unchecked = more.map(\.0.id).filter { !checkedPictures.contains($0) || (pictures[$0] != nil && pictures[$0]?.aspect == nil) }
            let fresh = unchecked.isEmpty ? [:] : await Self.pictures(of: unchecked, in: library)
            guard !Task.isCancelled, snapshot == request else { return }
            for id in unchecked {
                checkedPictures.insert(id)
            }
            pictures.merge(fresh) { _, new in new }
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
                request.query, limit: request.limit, tagged: request.tag, kind: request.kind, origin: request.origin
            )
            guard !Task.isCancelled else { return }
            let extra = hits.filter { !seen.contains($0.id) }.map { ($0.item, $0.snippet) }
            guard !extra.isEmpty else {
                similar = []
                return
            }
            let unchecked = extra.map(\.0.id).filter { !checkedPictures.contains($0) || (pictures[$0] != nil && pictures[$0]?.aspect == nil) }
            let fresh = unchecked.isEmpty ? [:] : await Self.pictures(of: unchecked, in: library)
            guard !Task.isCancelled else { return }
            for id in unchecked {
                checkedPictures.insert(id)
            }
            pictures.merge(fresh) { _, new in new }
            similar = await buildEntries(extra)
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

    private func buildEntries(_ found: [(Item, String)]) async -> [LibraryEntry] {
        let previews = await Self.capturedPreviews(for: found, pictures: pictures, in: library)
        var result = Array<LibraryEntry?>(repeating: nil, count: found.count)
        var missing: [(Int, EntryKey)] = []
        for (index, pair) in found.enumerated() {
            let (item, snippet) = pair
            let key = EntryKey(item: item, snippet: snippet, picture: pictures[item.id], captured: previews[item.id])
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
            (index, key, LibraryEntry(item: key.item, snippet: key.snippet, picture: key.picture, captured: key.captured))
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
