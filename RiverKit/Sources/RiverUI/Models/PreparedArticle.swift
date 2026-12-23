import Foundation
import RiverEditor
import RiverLibrary

@MainActor
public struct PreparedArticle {
    public nonisolated let id: UUID
    public nonisolated let entry: LibraryEntry
    public nonisolated let initial: (text: String, version: Data)?
    public nonisolated let isGone: Bool
    public nonisolated let pictures: [String: EditorPicture]
    public let webView: EditorWebView?

    public init(
        id: UUID,
        entry: LibraryEntry,
        initial: (text: String, version: Data)?,
        isGone: Bool,
        pictures: [String: EditorPicture],
        webView: EditorWebView?
    ) {
        self.id = id
        self.entry = entry
        self.initial = initial
        self.isGone = isGone
        self.pictures = pictures
        self.webView = webView
    }
}
