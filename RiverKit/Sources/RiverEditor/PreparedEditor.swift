import CoreGraphics

public struct EditorNote: Sendable {
    let images: [String: EditorImage]
    let cover: String?
    let title: String
    let text: String
    let bottomInset: CGFloat
    let loadImage: EditorImageLoader?

    public init(
        images: [String: EditorImage] = [:],
        cover: String? = nil,
        title: String = "",
        text: String = "",
        bottomInset: CGFloat = 120,
        loadImage: EditorImageLoader? = nil
    ) {
        self.images = images
        self.cover = cover
        self.title = title
        self.text = text
        self.bottomInset = bottomInset
        self.loadImage = loadImage
    }
}

@MainActor
public struct PreparedEditor {
    let view: EditorWebView

    public func discard() {
        EditorPool.shared.recycle(view)
    }
}

extension EditorStage {
    public func prepare(
        focusesTitle: Bool = false, note find: @MainActor () async -> EditorNote?
    ) async -> PreparedEditor? {
        let view = EditorPool.shared.take()
        stage(view)
        let note = await find()
        await view.waitUntilReady()
        guard !Task.isCancelled, let note else {
            discard(view)
            return nil
        }
        await view.load(
            images: note.images, cover: note.cover, title: note.title, text: note.text,
            bottomInset: note.bottomInset, loadImage: note.loadImage
        )
        guard !Task.isCancelled else {
            discard(view)
            return nil
        }
        release(view)
        view.focusesTitle = focusesTitle
        return PreparedEditor(view: view)
    }
}
