public import Foundation
import GRDB
import UniformTypeIdentifiers
import ZIPFoundation

public enum LibraryExport {
    public typealias Progress = @Sendable (_ done: Int, _ total: Int) async -> Void

    static let missingName = "Not on this device.txt"
    static let capturedName = "Captured text.md"
    private static let longestName = 80

    public static func fileName(for title: String, fallback: String = "Note") -> String {
        let clean = title.components(separatedBy: .controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/\\:")))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return clean.isEmpty ? fallback : String(clean.prefix(longestName)).trimmingCharacters(in: .whitespaces)
    }

    @concurrent
    @discardableResult
    public static func write(_ library: Library, to destination: URL, progress: Progress = { _, _ in }) async throws -> Int {
        let ids = try await library.read { try Items.ids($0, startingWith: "", trashed: false, limit: .max) }
        let archive = try Archive(url: destination, accessMode: .create)
        var writer = Writer(archive: archive)
        await progress(0, ids.count)
        for (index, id) in ids.enumerated() {
            try Task.checkCancellation()
            guard let item = try await library.read({ try Items.get($0, id) }) else { continue }
            let files = try await library.files(of: id).originals
            let captured = item.kind == .link ? try await library.capturedText(of: id, preferred: nil)?.text : nil
            try writer.add(item, files: files, captured: captured)
            if (index + 1).isMultiple(of: 10) || index + 1 == ids.count {
                await progress(index + 1, ids.count)
            }
        }
        try writer.finish()
        return writer.items
    }

    private struct Writer {
        let archive: Archive
        private(set) var items = 0
        private var taken: Set<String> = []
        private var missing: [String] = []

        init(archive: Archive) {
            self.archive = archive
        }

        mutating func add(_ item: Item, files: [FileInfo], captured: String?) throws {
            let kind = item.kind ?? .note
            let heading = Titled(item.text).title
            let firstLine = item.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let title = (heading.isEmpty ? firstLine : heading).replacing(#/^#+\s*/#, with: "").replacing(#/!?\[(.*?)\]\(.*?\)/#) { $0.output.1 }
                .replacing(#/[*`]/#, with: "").trimmingCharacters(in: .whitespaces)
            let name = LibraryExport.fileName(for: title.isEmpty ? item.sourceName ?? "" : title, fallback: kind.fallback)
            let hasFolder = !files.isEmpty || captured?.isEmpty == false
            let place = free(name, in: "\(kind.folder)/")
            let folder = hasFolder ? "\(kind.folder)/\(place)/" : "\(kind.folder)/"
            let page = "\(hasFolder ? name : place).md"
            var used: Set<String> = [page.lowercased(), LibraryExport.capturedName.lowercased()]
            var links: [String] = []

            for file in files {
                let original = (file.name as NSString).lastPathComponent
                let saved = Self.unique(original.isEmpty ? "File" : original, besides: &used)
                switch (file.contents, file.preview) {
                case (.local(let url, _), _) where FileManager.default.fileExists(atPath: url.path):
                    try archive.addEntry(with: folder + saved, fileURL: url, compressionMethod: .none)
                case (_, let preview?) where UTType(file.type)?.conforms(to: .image) == true:
                    try write(preview, to: folder + saved, at: item.createdAt)
                    missing.append("\(folder)\(saved) (a small preview was saved instead)")
                default:
                    missing.append(folder + saved)
                    continue
                }
                if !item.text.contains(NotePicture.address(of: saved)), !item.text.contains(saved) {
                    let isImage = UTType(file.type)?.conforms(to: .image) == true
                    links.append(isImage ? NotePicture.line(of: saved) : "[\(saved)](\(NotePicture.address(of: saved)))")
                }
            }
            if let captured, !captured.isEmpty {
                try write(Data(captured.utf8), to: folder + LibraryExport.capturedName, at: item.createdAt)
                links.append("[Captured text](\(NotePicture.address(of: LibraryExport.capturedName)))")
            }
            let text = [Self.facts(of: item), item.text, links.joined(separator: "\n\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
            try write(Data((text + "\n").utf8), to: folder + page, at: item.editedAt)
            items += 1
        }

        func finish() throws {
            guard !missing.isEmpty else { return }
            let text = "These files are not on this device yet. Let River finish syncing, then export again.\n\n"
                + missing.joined(separator: "\n") + "\n"
            try write(Data(text.utf8), to: LibraryExport.missingName, at: Date())
        }

        private func write(_ data: Data, to path: String, at date: Date) throws {
            try archive.addEntry(
                with: path, type: .file, uncompressedSize: Int64(data.count), modificationDate: date, compressionMethod: .deflate
            ) { position, size in
                let start = data.startIndex + Int(position)
                return data.subdata(in: start..<start + size)
            }
        }

        private mutating func free(_ name: String, in folder: String) -> String {
            var number = 1
            while true {
                let next = number == 1 ? name : "\(name) \(number)"
                if taken.insert((folder + next).lowercased()).inserted { return next }
                number += 1
            }
        }

        private static func unique(_ name: String, besides used: inout Set<String>) -> String {
            let stem = (name as NSString).deletingPathExtension
            let ending = (name as NSString).pathExtension
            var number = 1
            while true {
                let next = number == 1 ? name : ending.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ending)"
                if used.insert(next.lowercased()).inserted { return next }
                number += 1
            }
        }

        private static func facts(of item: Item) -> String {
            var lines = ["created: \(item.createdAt.formatted(.iso8601))", "edited: \(item.editedAt.formatted(.iso8601))"]
            if !item.tags.isEmpty {
                lines.append("tags: [\(item.tags.sorted().map(quoted).joined(separator: ", "))]")
            }
            if let link = item.link {
                lines.append("source: \(quoted(link.absoluteString))")
            } else if let name = item.sourceName {
                lines.append("source: \(quoted(name))")
            }
            if item.isPinned {
                lines.append("pinned: true")
            }
            return (["---"] + lines + ["---"]).joined(separator: "\n")
        }

        private static func quoted(_ text: String) -> String {
            let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .components(separatedBy: .newlines).joined(separator: " ")
            return "\"\(escaped)\""
        }
    }
}

extension Item.Kind {
    fileprivate var folder: String {
        switch self {
        case .note: "Notes"
        case .doc: "Docs"
        case .picture: "Screens"
        case .link: "Links"
        case .file: "Files"
        }
    }

    fileprivate var fallback: String {
        switch self {
        case .note, .doc: "Untitled"
        case .picture: "Image"
        case .link: "Link"
        case .file: "File"
        }
    }
}
