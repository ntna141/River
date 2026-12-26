import Foundation
import RiverEditor

@MainActor
public struct PreparedArticle {
    public nonisolated let id = UUID()
    public nonisolated let loaded: LoadedNote
    public let editor: PreparedEditor?

    public init(_ loaded: LoadedNote, editor: PreparedEditor?) {
        self.loaded = loaded
        self.editor = editor
    }
}
