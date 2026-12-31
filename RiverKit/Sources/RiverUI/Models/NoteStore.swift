import CoreGraphics
import Foundation
import RiverLibrary

public protocol NoteStore: AnyObject, Sendable {
    func state(of id: Item.ID) async throws -> (text: String, version: Data)?
    func version(of id: Item.ID) async throws -> Data?
    func save(
        _ text: String, of id: Item.ID, basedOn version: Data
    ) async throws -> (text: String, version: Data, typedVersion: Data)
    func addNote(_ text: String, tags: Set<String>) async throws -> (entry: LibraryEntry, text: String, version: Data)
    func addPicture(_ picture: EncodedCatch, to item: Item.ID) async throws -> String
    func copyPicture(_ file: FileID, to item: Item.ID) async throws -> String
    func pictures(of id: Item.ID) async throws -> [String: EditorPicture]
    func files(of id: Item.ID) async throws -> [FileInfo]
    func capturedText(of id: Item.ID, preferred: FileID?) async throws -> (file: FileID, text: String)?
    func thumbnail(of file: FileID, maxSide: Int) async throws -> CGImage?
    func sources(of id: Item.ID) async throws -> [SourceLink]
    func makeNote(from file: FileID) async throws -> LibraryEntry
    func tags(of id: Item.ID?) async throws -> (available: [String], chosen: [String]?)
    func addTag(_ name: String, to id: Item.ID) async throws
    func removeTag(_ name: String, from id: Item.ID) async throws
    func beginEditing(_ id: Item.ID) async
    func endEditing(_ id: Item.ID) async
    func updates() async -> AsyncStream<Void>
}

extension Library: NoteStore {
    public func addNote(_ text: String, tags: Set<String>) throws -> (entry: LibraryEntry, text: String, version: Data) {
        let (item, version) = try addDraft(text, tags: tags)
        return (LibraryEntry(item: item, snippet: "", picture: nil), item.text, version)
    }

    public nonisolated func pictures(of id: Item.ID) async throws -> [String: EditorPicture] {
        await EditorPicture.pictures(of: id, in: self)
    }

    public nonisolated func makeNote(from file: FileID) async throws -> LibraryEntry {
        LibraryEntry(item: try await item(note(from: file)), snippet: "", picture: nil)
    }

    public nonisolated func tags(of id: Item.ID?) async throws -> (available: [String], chosen: [String]?) {
        let available = try await tagInfos().map(\.name)
        guard let id, let item = try? await item(id) else { return (available, nil) }
        return (available, item.tags.filter { $0 != item.origin }.sorted())
    }

    public func addTag(_ name: String, to id: Item.ID) throws {
        try tag(id, name)
    }

    public func removeTag(_ name: String, from id: Item.ID) throws {
        try untag(id, name)
    }
}
