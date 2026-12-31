#if os(macOS)
import Foundation
import OSLog
import RiverHelperLink
import RiverLibrary
import UniformTypeIdentifiers

@MainActor
public final class NoteHost {
    private static let mostPictureBytes = 11 << 20
    private static let smallestSide = 64

    private let library: Library
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "NoteHost")
    private var editing: [Item.ID: Int] = [:]

    public init(library: Library) {
        self.library = library
    }

    public func answer(_ request: HelperNoteRequest) async -> HelperNoteReply {
        do {
            return try await reply(to: request)
        } catch LibraryError.unknownItem {
            return .gone
        } catch {
            logger.error("Notch note request failed: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    public func thumbnail(of file: FileID, maxSide: Int) async -> Data? {
        var side = maxSide
        while side >= Self.smallestSide {
            guard let data = try? await library.thumbnailData(of: file, maxSide: side)?.data else { return nil }
            if data.count <= Self.mostPictureBytes { return data }
            side = side * 3 / 4
        }
        return nil
    }

    public func endAllEditing() async {
        let left = editing
        editing = [:]
        for (id, count) in left {
            for _ in 0..<count {
                await library.endEditing(id)
            }
        }
    }

    private func reply(to request: HelperNoteRequest) async throws -> HelperNoteReply {
        switch request {
        case .load(let id):
            return .loaded(try await detail(of: Item.ID(rawValue: id)))
        case .state(let id):
            guard let state = try await library.state(of: Item.ID(rawValue: id)) else { return .gone }
            return .text(state.text, version: state.version)
        case .version(let id):
            guard let version = try await library.version(of: Item.ID(rawValue: id)) else { return .gone }
            return .version(version)
        case .create(let text, let tags):
            let created = try await library.addNote(text, tags: Set(tags))
            editing[created.entry.id, default: 0] += 1
            return .created(created.entry.helperEntry, text: created.text, version: created.version)
        case .save(let id, let text, let version):
            let saved = try await library.save(text, of: Item.ID(rawValue: id), basedOn: version)
            return .saved(saved.text, version: saved.version, typedVersion: saved.typedVersion)
        case .addPicture(let id, let path, let type):
            let picture = EncodedCatch(file: URL(fileURLWithPath: path), type: UTType(type) ?? .heic)
            return .addedPicture(name: try await library.addPicture(picture, to: Item.ID(rawValue: id)))
        case .copyPicture(let id, let file):
            return .addedPicture(name: try await library.copyPicture(FileID(rawValue: file), to: Item.ID(rawValue: id)))
        case .pictures(let id):
            return .pictures(try await library.pictures(of: Item.ID(rawValue: id)).values.map(\.helperPicture))
        case .files(let id):
            return .files(try await library.files(of: Item.ID(rawValue: id)).map(\.helperFile))
        case .capturedText(let id, let preferred):
            let found = try await library.capturedText(of: Item.ID(rawValue: id), preferred: preferred.map(FileID.init(rawValue:)))
            return found.map { .capturedText($0.text, fileID: $0.file.rawValue) } ?? .noCapturedText
        case .sources(let id):
            return .sources(try await library.sources(of: Item.ID(rawValue: id)).map { HelperSource(title: $0.title, url: $0.url) })
        case .makeNote(let file):
            return .madeNote(try await library.makeNote(from: FileID(rawValue: file)).helperEntry)
        case .tags(let id):
            let tags = try await library.tags(of: id.map(Item.ID.init(rawValue:)))
            return .tags(available: tags.available, chosen: tags.chosen)
        case .addTag(let id, let tag):
            try await library.addTag(tag, to: Item.ID(rawValue: id))
            return .done
        case .removeTag(let id, let tag):
            try await library.removeTag(tag, from: Item.ID(rawValue: id))
            return .done
        case .beginEditing(let id):
            let id = Item.ID(rawValue: id)
            editing[id, default: 0] += 1
            await library.beginEditing(id)
            return .done
        case .endEditing(let id):
            let id = Item.ID(rawValue: id)
            guard let count = editing[id] else { return .done }
            editing[id] = count > 1 ? count - 1 : nil
            await library.endEditing(id)
            return .done
        }
    }

    private func detail(of id: Item.ID) async throws -> HelperItemDetail {
        let item = try await library.item(id)
        async let state = library.state(of: id)
        async let pictures = library.pictures(of: id)
        let entry = LibraryEntry(item: item, snippet: "", picture: await LibraryModel.pictures(of: [id], in: library)[id])
        let current = try await state
        return HelperItemDetail(
            entry: entry.helperEntry, text: current?.text ?? item.text, version: current?.version,
            pictures: try await pictures.values.map(\.helperPicture), isGone: current == nil
        )
    }
}
#endif
