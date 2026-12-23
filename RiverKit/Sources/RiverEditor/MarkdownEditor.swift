import SwiftUI

@MainActor
public struct MarkdownEditor {
    @Binding public var text: String
    @Binding public var title: String
    public let isLoaded: Bool
    public let areImagesLoaded: Bool
    public let images: [String: EditorImage]
    public let cover: String?
    public let openCover: (() -> Void)?
    public let bottomInset: CGFloat
    public let loadImage: EditorImageLoader?
    public let controller: Controller
    public let prepared: EditorWebView?
    public let shown: () -> Void

    public init(
        text: Binding<String>,
        title: Binding<String>,
        isLoaded: Bool,
        areImagesLoaded: Bool,
        images: [String: EditorImage],
        cover: String? = nil,
        openCover: (() -> Void)? = nil,
        bottomInset: CGFloat = 120,
        loadImage: EditorImageLoader? = nil,
        controller: Controller,
        prepared: EditorWebView?,
        shown: @escaping () -> Void
    ) {
        _text = text
        _title = title
        self.isLoaded = isLoaded
        self.areImagesLoaded = areImagesLoaded
        self.images = images
        self.cover = cover
        self.openCover = openCover
        self.bottomInset = bottomInset
        self.loadImage = loadImage
        self.controller = controller
        self.prepared = prepared
        self.shown = shown
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(editor: self)
    }

    fileprivate func makeEditorView(coordinator: Coordinator) -> EditorWebView {
        let view = prepared ?? EditorPool.shared.take()
        controller.view = view
        coordinator.attach(view)
        return view
    }

    fileprivate func updateEditorView(_ view: EditorWebView, coordinator: Coordinator) {
        coordinator.editor = self
        controller.view = view
        coordinator.update()
    }

    fileprivate static func dismantleEditorView(_ view: EditorWebView, coordinator: Coordinator) {
        if coordinator.editor.controller.view === view {
            coordinator.editor.controller.view = nil
        }
        if coordinator.view === view {
            coordinator.view = nil
        }
        EditorPool.shared.recycle(view)
    }
}

#if os(macOS)
extension MarkdownEditor: NSViewRepresentable {
    public func makeNSView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    public func updateNSView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ view: EditorWebView, coordinator: Coordinator) {
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#else
extension MarkdownEditor: UIViewRepresentable {
    public func makeUIView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    public func updateUIView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    public static func dismantleUIView(_ view: EditorWebView, coordinator: Coordinator) {
        view.endEditing(true)
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#endif
