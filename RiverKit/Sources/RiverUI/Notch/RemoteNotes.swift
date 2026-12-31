#if os(macOS)
import CoreGraphics
import Foundation
import RiverHelperLink
import RiverLibrary

@MainActor
public final class RemoteNotes: NoteStore {
    private struct Failure: LocalizedError {
        var errorDescription: String? { "Try again." }
    }

    private let ask: @MainActor (HelperNoteRequest) async -> HelperNoteReply?
    private let picture: @MainActor (FileID, Int) async -> CGImage?
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init(
        ask: @escaping @MainActor (HelperNoteRequest) async -> HelperNoteReply?,
        picture: @escaping @MainActor (FileID, Int) async -> CGImage?
    ) {
        self.ask = ask
        self.picture = picture
    }

    public func changed() {
        for listener in listeners.values {
            listener.yield()
        }
    }

    public func updates() -> AsyncStream<Void> {
        let (stream, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listener.onTermination = { [weak self] _ in
            Task { @MainActor in self?.listeners[id] = nil }
        }
        listeners[id] = listener
        listener.yield()
        return stream
    }

    public func load(_ id: Item.ID) async throws -> LoadedNote? {
        switch await ask(.load(itemID: id.rawValue)) {
        case .loaded(let detail):
            return LoadedNote(
                entry: LibraryEntry(helper: detail.entry),
                initial: detail.isGone ? nil : detail.version.map { (detail.text, $0) },
                pictures: Self.named(detail.pictures, of: id)
            )
        case .gone: return nil
        default: throw Failure()
        }
    }

    public func state(of id: Item.ID) async throws -> (text: String, version: Data)? {
        switch await ask(.state(itemID: id.rawValue)) {
        case .text(let text, let version): return (text, version)
        case .gone: return nil
        default: throw Failure()
        }
    }

    public func version(of id: Item.ID) async throws -> Data? {
        switch await ask(.version(itemID: id.rawValue)) {
        case .version(let version): return version
        case .gone: return nil
        default: throw Failure()
        }
    }

    public func save(
        _ text: String, of id: Item.ID, basedOn version: Data
    ) async throws -> (text: String, version: Data, typedVersion: Data) {
        switch await ask(.save(itemID: id.rawValue, text: text, version: version)) {
        case .saved(let text, let version, let typedVersion): return (text, version, typedVersion)
        case .gone: throw LibraryError.unknownItem(id)
        default: throw Failure()
        }
    }

    public func addNote(_ text: String, tags: Set<String>) async throws -> (entry: LibraryEntry, text: String, version: Data) {
        guard case .created(let entry, let text, let version) = await ask(.create(text: text, tags: tags.sorted())) else {
            throw Failure()
        }
        return (LibraryEntry(helper: entry), text, version)
    }

    public func addPicture(_ picture: EncodedCatch, to item: Item.ID) async throws -> String {
        let request = HelperNoteRequest.addPicture(
            itemID: item.rawValue, path: picture.file.path, type: picture.type.identifier
        )
        guard case .addedPicture(let name) = await ask(request) else { throw Failure() }
        return name
    }

    public func copyPicture(_ file: FileID, to item: Item.ID) async throws -> String {
        let request = HelperNoteRequest.copyPicture(itemID: item.rawValue, fileID: file.rawValue)
        guard case .addedPicture(let name) = await ask(request) else { throw Failure() }
        return name
    }

    public func pictures(of id: Item.ID) async throws -> [String: EditorPicture] {
        guard case .pictures(let pictures) = await ask(.pictures(itemID: id.rawValue)) else { throw Failure() }
        return Self.named(pictures, of: id)
    }

    public func files(of id: Item.ID) async throws -> [FileInfo] {
        guard case .files(let files) = await ask(.files(itemID: id.rawValue)) else { throw Failure() }
        return files.map { FileInfo(helper: $0, item: id) }
    }

    public func capturedText(of id: Item.ID, preferred: FileID?) async throws -> (file: FileID, text: String)? {
        switch await ask(.capturedText(itemID: id.rawValue, preferredFileID: preferred?.rawValue)) {
        case .capturedText(let text, let file): return (FileID(rawValue: file), text)
        case .noCapturedText: return nil
        default: throw Failure()
        }
    }

    public func thumbnail(of file: FileID, maxSide: Int) async -> CGImage? {
        await picture(file, maxSide)
    }

    public func sources(of id: Item.ID) async throws -> [SourceLink] {
        guard case .sources(let sources) = await ask(.sources(itemID: id.rawValue)) else { throw Failure() }
        return sources.map { SourceLink(title: $0.title, url: $0.url) }
    }

    public func makeNote(from file: FileID) async throws -> LibraryEntry {
        guard case .madeNote(let entry) = await ask(.makeNote(fileID: file.rawValue)) else { throw Failure() }
        return LibraryEntry(helper: entry)
    }

    public func tags(of id: Item.ID?) async throws -> (available: [String], chosen: [String]?) {
        guard case .tags(let available, let chosen) = await ask(.tags(itemID: id?.rawValue)) else { throw Failure() }
        return (available, chosen)
    }

    public func addTag(_ name: String, to id: Item.ID) async throws {
        guard await ask(.addTag(itemID: id.rawValue, tag: name)) == .done else { throw Failure() }
    }

    public func removeTag(_ name: String, from id: Item.ID) async throws {
        guard await ask(.removeTag(itemID: id.rawValue, tag: name)) == .done else { throw Failure() }
    }

    public func beginEditing(_ id: Item.ID) async {
        _ = await ask(.beginEditing(itemID: id.rawValue))
    }

    public func endEditing(_ id: Item.ID) async {
        _ = await ask(.endEditing(itemID: id.rawValue))
    }

    private static func named(_ pictures: [HelperPicture], of id: Item.ID) -> [String: EditorPicture] {
        Dictionary(pictures.map { ($0.file.name, EditorPicture(helper: $0, itemID: id)) }, uniquingKeysWith: { first, _ in first })
    }
}
#endif
