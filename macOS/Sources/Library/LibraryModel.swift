import CoreGraphics
import Foundation
import ImageIO
import Observation
import RiverKit
import UniformTypeIdentifiers

struct LibraryEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case doc, screen
    }

    struct Picture: Equatable, Sendable {
        let file: FileID
        let aspect: Double?
    }

    let item: Item
    let picture: Picture?
    let kind: Kind
    let title: String
    let excerpt: String
    let tags: [String]
    let isSnippet: Bool

    var id: Item.ID { item.id }
    var isTall: Bool { kind == .screen && (picture?.aspect ?? 1.5) < 0.8 }

    var from: String {
        let day = item.createdAt.formatted(
            Calendar.current.isDateInToday(item.createdAt) ? .dateTime.hour().minute() : .dateTime.day().month()
        )
        return item.origin.map { "\($0)  ·  \(day)" } ?? day
    }

    init(item: Item, snippet: String, picture: Picture?) {
        self.item = item
        self.picture = picture
        kind = item.text.isEmpty && picture != nil ? .screen : .doc
        isSnippet = !snippet.isEmpty

        var lines = item.text.prefix(1500).split(separator: "\n", omittingEmptySubsequences: true)
        let firstLine = lines.first.map { Plain.text(String($0)) } ?? ""
        if case .app(_, _, let window?, _) = item.source, !window.isEmpty {
            title = window
        } else if kind == .screen {
            title = item.origin ?? "Screenshot"
        } else {
            title = firstLine.isEmpty ? "Empty note" : firstLine
        }
        if firstLine == title, !lines.isEmpty {
            lines.removeFirst()
        }
        excerpt = Plain.text(snippet.isEmpty ? lines.joined(separator: "\n") : snippet)

        let origin = item.origin.map { $0.lowercased() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        tags = item.tags.sorted { ($0 == origin ? 0 : 1, $0) < ($1 == origin ? 0 : 1, $1) }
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
        var limit = Request.page

        var isSearch: Bool { !query.allSatisfy(\.isWhitespace) }
    }

    let library: Library
    var request = Request()
    private(set) var entries: [LibraryEntry] = []
    private(set) var tabs: [String] = []
    private(set) var failure: String?
    private(set) var isLoaded = false
    private var pictures: [Item.ID: LibraryEntry.Picture] = [:]

    init(library: Library) {
        self.library = library
    }

    func search(_ query: String) {
        request.query = query
        request.limit = Request.page
    }

    func pick(_ tag: String?) {
        request.tag = request.tag == tag ? nil : tag
        request.limit = Request.page
    }

    func loadMore() {
        if entries.count == request.limit {
            request.limit += Request.page
        }
    }

    func watch(_ request: Request) async {
        for await _ in await library.updates() {
            await load(request)
        }
    }

    private func load(_ request: Request) async {
        do {
            let found = request.isSearch
                ? try await library.search(request.query, limit: request.limit, tagged: request.tag).map { ($0.item, $0.snippet) }
                : try await library.items(limit: request.limit, tagged: request.tag).map { ($0, "") }
            let fresh = await Self.pictures(of: found.map(\.0.id).filter { pictures[$0] == nil }, in: library)
            let counts = try await library.tags()
            guard !Task.isCancelled else { return }
            pictures.merge(fresh) { _, new in new }
            entries = found.map { LibraryEntry(item: $0.0, snippet: $0.1, picture: pictures[$0.0.id]) }
            var top = counts.prefix(8).map(\.tag)
            if let tag = request.tag, !top.contains(tag) {
                top.append(tag)
            }
            tabs = top
            failure = nil
            isLoaded = true
        } catch {
            failure = error.localizedDescription
        }
    }

    @concurrent
    private static func pictures(of items: [Item.ID], in library: Library) async -> [Item.ID: LibraryEntry.Picture] {
        var found: [Item.ID: LibraryEntry.Picture] = [:]
        for item in items {
            let files = (try? await library.files(of: item)) ?? []
            if let file = files.first(where: { UTType($0.type)?.conforms(to: .image) == true }) {
                found[item] = LibraryEntry.Picture(file: file.id, aspect: aspect(of: file))
            }
        }
        return found
    }

    private nonisolated static func aspect(of file: FileInfo) -> Double? {
        guard case .local(let url, _) = file.contents,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, height > 0
        else { return nil }
        let crop = file.crop
        return width * (crop?.width ?? 1) / (height * (crop?.height ?? 1))
    }
}
