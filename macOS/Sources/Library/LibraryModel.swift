import Foundation
import Observation
import OSLog
import RiverKit
import UniformTypeIdentifiers

private let log = Logger(subsystem: "River", category: "LibraryModel")

struct LibraryEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case text, screen
    }

    struct Picture: Equatable, Sendable {
        let file: FileID
        let aspect: Double?
    }

    let id: Item.ID
    let link: URL?
    let from: String
    let day: String
    let app: String?
    let appID: String?
    let picture: Picture?
    let kind: Kind
    let title: String
    let excerpt: String
    let tags: [String]
    let isSnippet: Bool
    let topics: [String]
    let isPinned: Bool

    var isTall: Bool { kind == .screen && (picture?.aspect ?? 1.5) < 0.8 }

    init(item: Item, snippet: String, picture: Picture?) {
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
        case .picture where picture != nil: .screen
        default: note.body.isEmpty && picture != nil ? .screen : .text
        }
        isSnippet = !snippet.isEmpty

        let heading = Plain.text(note.title)
        if !heading.isEmpty {
            title = heading
        } else if case .app(_, _, let window?, _) = item.source, !window.isEmpty {
            title = window
        } else if kind == .screen {
            title = item.sourceName ?? "Screenshot"
        } else {
            title = "Untitled"
        }
        excerpt = String(Plain.text(snippet.isEmpty ? note.body : snippet).prefix(400))

        topics = item.tags.filter { $0 != item.origin }.sorted()
        tags = (item.origin.map { [$0] } ?? []) + topics
    }

    var site: String? {
        link.flatMap(Self.site(of:))
    }

    private static func site(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}

enum Plain {
    static func text(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> String? in
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("![") || line.hasPrefix("```") || line.allSatisfy({ "-*_=".contains($0) }) {
                return nil
            }
            line = String(line.drop { $0 == "#" || $0 == ">" || $0 == " " })
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line.removeFirst(2)
            }
            let shown = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                .map { String($0.characters) } ?? line
            return shown.isEmpty ? nil : shown
        }
        .joined(separator: " ")
    }
}

@MainActor @Observable
final class LibraryModel {
    struct Request: Equatable {
        static let page = 120

        var query = ""
        var tag: String?
        var origin: String?
        var kind: Item.Kind?
        var limit = Request.page

        var isSearch: Bool { !query.allSatisfy(\.isWhitespace) }
    }

    let library: Library
    var request = Request()
    private(set) var entries: [LibraryEntry] = []
    private(set) var similar: [LibraryEntry] = []
    private(set) var tabs: [String] = []
    private var created: Set<String> = []
    private(set) var failure: String?
    private(set) var isLoaded = false
    private(set) var isSearchingMeaning = false
    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    private var isHoldingUpdates = false
    private var pendingEntries: [LibraryEntry]?
    private var pendingTabs: [String]?
    private var releaseTask: Task<Void, Never>?

    init(library: Library) {
        self.library = library
    }

    func holdUpdates() {
        releaseTask?.cancel()
        releaseTask = nil
        isHoldingUpdates = true
    }

    func releaseUpdates(after delay: Duration = .zero) {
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
    }

    func search(_ query: String) {
        releaseUpdates()
        request.query = query
        request.limit = Request.page
    }

    func show(_ kind: Item.Kind?) {
        guard request.kind != kind else { return }
        releaseUpdates()
        request.kind = kind
        request.limit = Request.page
    }

    var picked: String? {
        request.tag ?? request.origin
    }

    func pick(_ name: String?) {
        releaseUpdates()
        let next = name == picked ? nil : name
        let isTag = next.map(created.contains) ?? false
        request.tag = isTag ? next : nil
        request.origin = isTag ? nil : next
        request.limit = Request.page
    }

    func add(_ tag: String) {
        let name = tag.precomposedStringWithCanonicalMapping
        guard !name.isEmpty else { return }
        releaseUpdates()
        if !tabs.contains(name) {
            tabs.insert(name, at: 0)
        }
        created.insert(name)
        Task {
            do {
                try await library.createTag(name)
            } catch {
                log.error("could not make the tag \(name, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            request.tag = name
            request.origin = nil
            request.kind = nil
            request.limit = Request.page
        }
    }

    func rename(_ tag: String, to name: String) {
        let name = name.precomposedStringWithCanonicalMapping
        guard !name.isEmpty, name != tag else { return }
        releaseUpdates()
        if let place = tabs.firstIndex(of: tag) {
            if tabs.contains(name) {
                tabs.remove(at: place)
            } else {
                tabs[place] = name
            }
        }
        created.remove(tag)
        created.insert(name)
        Task {
            do {
                try await library.renameTag(tag, to: name)
            } catch {
                log.error("could not rename the tag \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            if request.tag == tag {
                request.tag = name
                request.limit = Request.page
            }
        }
    }

    func remove(_ tag: String) {
        releaseUpdates()
        tabs.removeAll { $0 == tag }
        created.remove(tag)
        Task {
            do {
                try await library.deleteTag(tag)
            } catch {
                log.error("could not remove the tag \(tag, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            if request.tag == tag {
                request.tag = nil
                request.limit = Request.page
            }
        }
    }

    func loadMore() {
        if entries.count == request.limit {
            request.limit += Request.page
        }
    }

    func delete(_ entry: LibraryEntry) async -> Bool {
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

    func delete(_ ids: Set<Item.ID>) async -> Bool {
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

    func tag(_ ids: Set<Item.ID>, with tag: String) async -> Bool {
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

    func untag(_ ids: Set<Item.ID>, from tag: String) async -> Bool {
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

    func setPinned(_ isPinned: Bool, _ entry: LibraryEntry) async -> Bool {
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

    func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) async -> Bool {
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

    func note(from picture: LibraryEntry.Picture, of entry: LibraryEntry) async throws -> LibraryEntry {
        do {
            let added = try await library.note(from: picture.file)
            return LibraryEntry(item: try await library.item(added), snippet: "", picture: nil)
        } catch {
            log.error("could not make a note from \(entry.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    func newNote(tagged tag: String?) async throws -> LibraryEntry {
        do {
            let added = try await library.add(tags: tag.map { [$0] } ?? [], kind: .note)
            return LibraryEntry(item: try await library.item(added), snippet: "", picture: nil)
        } catch {
            log.error("could not make a new note: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    private static let meaningDelay = Duration.milliseconds(250)
    private static let meaningMinimumLength = 2

    func watch(_ request: Request) async {
        var meaningTask: Task<Void, Never>?
        defer { meaningTask?.cancel() }
        if !request.isSearch {
            similar = []
            isSearchingMeaning = false
        }
        for await _ in await library.updates() {
            if Task.isCancelled { break }
            meaningTask?.cancel()
            guard let base = await load(request) else { continue }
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

    private func load(_ request: Request) async -> [(Item, String)]? {
        do {
            let found = request.isSearch
                ? try await library.searchText(
                    request.query, limit: request.limit, tagged: request.tag, kind: request.kind, origin: request.origin
                ).map { ($0.item, $0.snippet) }
                : try await library.items(
                    limit: request.limit, tagged: request.tag, kind: request.kind, origin: request.origin, previewOnly: true
                ).map { ($0, "") }
            let fresh = await Self.pictures(of: found.map(\.0.id).filter { pictures[$0]?.aspect == nil }, in: library)
            let made = try await library.createdTags()
            guard !Task.isCancelled else { return nil }
            pictures.merge(fresh) { _, new in new }
            let nextEntries = found.map { LibraryEntry(item: $0.0, snippet: $0.1, picture: pictures[$0.0.id]) }
            created = Set(made)
            var top = made
            if let picked = request.tag ?? request.origin, !top.contains(picked) {
                top.append(picked)
            }
            if isHoldingUpdates {
                pendingEntries = nextEntries
                pendingTabs = top
            } else {
                entries = nextEntries
                tabs = top
            }
            failure = nil
            isLoaded = true
            return found
        } catch {
            failure = error.localizedDescription
            return nil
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
            let fresh = await Self.pictures(of: extra.map(\.0.id).filter { pictures[$0]?.aspect == nil }, in: library)
            guard !Task.isCancelled else { return }
            pictures.merge(fresh) { _, new in new }
            similar = extra.map { LibraryEntry(item: $0.0, snippet: $0.1, picture: pictures[$0.0.id]) }
        } catch {
            log.error("could not search by meaning: \(String(describing: error), privacy: .public)")
        }
    }

    var userTags: [String] {
        tabs.filter { created.contains($0) }
    }

    func isSource(_ tag: String) -> Bool {
        !created.contains(tag)
    }

    @concurrent
    private static func pictures(of items: [Item.ID], in library: Library) async -> [Item.ID: LibraryEntry.Picture] {
        var found: [Item.ID: LibraryEntry.Picture] = [:]
        for item in items {
            let images = ((try? await library.files(of: item)) ?? []).filter { UTType($0.type)?.conforms(to: .image) == true }
            if let file = images.first(where: { $0.name.wholeMatch(of: /image-\d+\..+/) == nil }) ?? images.first {
                let size = file.imageShape()?.size
                found[item] = LibraryEntry.Picture(file: file.id, aspect: size.map { $0.width / $0.height })
            }
        }
        return found
    }
}
