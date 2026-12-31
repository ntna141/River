import SwiftUI

@MainActor
struct EditorSurface {
    @Binding var text: String
    @Binding var title: String
    let joinsTitle: Bool
    let isLoaded: Bool
    let areImagesLoaded: Bool
    let images: [String: EditorImage]
    let cover: String?
    let openCover: (() -> Void)?
    let bottomInset: CGFloat
    let loadImage: EditorImageLoader?
    let addImage: EditorImageAdder
    let copyImage: EditorImageCopier?
    let controller: MarkdownEditor.Controller
    let prepared: PreparedEditor?
    let shown: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(editor: self)
    }

    fileprivate func makeEditorView(coordinator: Coordinator) -> EditorWebView {
        let view = prepared?.view ?? EditorPool.shared.take()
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
        coordinator.placePasted()
        EditorPool.shared.recycle(view)
    }
}

#if os(macOS)
extension EditorSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    func updateNSView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ view: EditorWebView, coordinator: Coordinator) {
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#else
extension EditorSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    func updateUIView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ view: EditorWebView, coordinator: Coordinator) {
        view.endEditing(true)
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#endif
