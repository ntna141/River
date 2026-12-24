import RiverDesign
import RiverEditor
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry?
    let activeTag: String?
    let focusTitle: Bool
    let pick: (String) -> Void
    private let fallbackDay: String

    @Environment(\.dismiss) private var dismiss
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var tags: EntryTags
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture] = [:]
    @State private var arePicturesLoaded: Bool
    @State private var isEditorShown = false
    @State private var isLeaving = false
    @State private var isAddingTag = false
    @State private var sources: [SourceLink] = []

    init(
        library: Library,
        entry: LibraryEntry?,
        initialTag: String? = nil,
        activeTag: String?,
        focusTitle: Bool = false,
        pick: @escaping (String) -> Void
    ) {
        self.library = library
        self.entry = entry
        let initialTags = entry?.topics ?? (initialTag.map { [$0] } ?? [])
        self.activeTag = activeTag
        self.focusTitle = focusTitle
        self.pick = pick
        self.fallbackDay = Date().formatted(.dateTime.hour().minute())
        let draft = entry.map { Draft(library: library, id: $0.id) } ?? Draft(library: library, initialTags: initialTags)
        _draft = State(initialValue: draft)
        _tags = State(initialValue: EntryTags(library: library, draft: draft, initialTags: initialTags))
        _arePicturesLoaded = State(initialValue: entry == nil)
    }

    private var activeEntry: LibraryEntry? {
        entry ?? draft.createdEntry
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                DetailBar(close: {
                    leaveEditor()
                    dismiss()
                }, horizontalPadding: 16) {
                    trail
                } actions: {
                    if draft.isLoaded && !draft.isGone && draft.hasText {
                        ShareDraftButton(draft: draft)
                    }
                }

                if draft.isGone {
                    ContentUnavailableView("This note is gone", systemImage: "trash")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    tagBar
                        .task { await tags.follow() }
                        .sheet(isPresented: $isAddingTag) {
                            ArticleTagPicker(tags: tags)
                        }
                    editor
                }
            }
            .ignoresSafeArea(.all, edges: .bottom)

            if draft.isLoaded && !draft.isGone {
                EditorTools(controller: controller, draft: draft, toast: toast)
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .background(InteractivePopEnabler(onLeave: leaveEditor))
        .onAppear { isLeaving = false }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await draft.follow()
        }
        .task(id: activeEntry?.id) {
            guard let id = activeEntry?.id else {
                sources = []
                return
            }
            sources = (try? await library.sources(of: id)) ?? []
        }
        .task {
            for await _ in await library.updates() {
                await loadPictures()
            }
        }
    }

    private var tagBar: some View {
        TagChipRow(
            tags: TagNames.ordered(tags.names, picked: activeTag),
            add: {
                controller.endEditing()
                isAddingTag = true
            },
            remove: tags.remove,
            pick: { tag in
                leaveEditor()
                pick(tag)
            }
        )
        .padding(.horizontal, 20)
    }

    private var trail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let activeEntry {
                    if let app = activeEntry.app {
                        SourceApp(name: app, link: activeEntry.link)
                    }
                    Text(activeEntry.day)
                    if sources.count > 1 {
                        Text("·")
                        SourcesValue(sources: sources, page: activeEntry.link, site: activeEntry.site)
                    } else if let link = activeEntry.link, let site = activeEntry.site {
                        Text("·")
                        LinkValue(link: link, site: site)
                    }
                } else {
                    Text(fallbackDay)
                }
            }
        }
    }

    private var coverPicture: String? {
        guard let activeEntry, activeEntry.kind.isCapture, let fileID = activeEntry.picture?.file else { return nil }
        return pictures.first { $0.value.file.id == fileID }?.key
    }

    private var editor: some View {
        ZStack(alignment: .top) {
            ArticleEditor(
                draft: draft,
                arePicturesLoaded: arePicturesLoaded,
                pictures: pictures,
                coverPicture: coverPicture,
                library: library,
                addPicture: addPicture,
                controller: controller
            ) {
                if focusTitle && !isEditorShown && !isAddingTag && !isLeaving {
                    controller.focusTitle()
                }
                isEditorShown = true
            }
            if !isEditorShown {
                Palette.page
            }
        }
    }

    private func leaveEditor() {
        isLeaving = true
        controller.endEditing()
    }

    private func addPicture(_ data: Data) async -> String? {
        let name = await draft.addPicture(data)
        if name == nil {
            toast.show("Could not add image", symbol: "exclamationmark.triangle")
        }
        return name
    }

    private func loadPictures() async {
        guard let id = entry?.id ?? draft.id else {
            arePicturesLoaded = true
            return
        }
        let found = await EditorPicture.pictures(of: id, in: library)
        if found != pictures {
            pictures = found
        }
        arePicturesLoaded = true
    }
}

private struct ArticleEditor: View {
    let draft: Draft
    let arePicturesLoaded: Bool
    let pictures: [String: EditorPicture]
    let coverPicture: String?
    let library: Library
    let addPicture: EditorImageAdder
    let controller: MarkdownEditor.Controller
    let shown: () -> Void

    var body: some View {
        MarkdownEditor(
            text: Bindable(draft).body,
            title: Bindable(draft).title,
            isLoaded: draft.isLoaded,
            arePicturesLoaded: arePicturesLoaded,
            pictures: pictures,
            coverPicture: coverPicture,
            library: library,
            addPicture: addPicture,
            controller: controller,
            shown: shown
        )
    }
}

private struct EditorTools: View {
    let controller: MarkdownEditor.Controller
    let draft: Draft
    let toast: Toast

    var body: some View {
        HStack(spacing: Toolbar.gap) {
            FormattingToolbar(controller: controller)
            KeyboardActionButton(controller: controller, draft: draft, toast: toast)
                .toolbarGroup()
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .docked()
    }
}

private struct KeyboardActionButton: View {
    let controller: MarkdownEditor.Controller
    let draft: Draft
    let toast: Toast
    @State private var isKeyboardUp = false

    var body: some View {
        Group {
            if isKeyboardUp {
                ToolButton(symbol: "keyboard.chevron.compact.down", help: "Hide keyboard", action: controller.endEditing)
            } else {
                ToolButton(symbol: "square.on.square", help: "Copy text") {
                    Clipboard.copy(draft.text)
                    toast.show("Text copied")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardUp = false
        }
    }
}

private struct ShareDraftButton: View {
    let draft: Draft

    var body: some View {
        Button("Share", systemImage: "square.and.arrow.up", action: presentShare)
            .buttonStyle(.icon(isFilled: false))
    }

    private func presentShare() {
        let text = draft.text
        guard !text.isEmpty,
              let window = UIApplication.shared.connectedScenes
                  .compactMap({ ($0 as? UIWindowScene)?.keyWindow })
                  .first,
              var top = window.rootViewController
        else { return }
        while let presented = top.presentedViewController {
            top = presented
        }
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.maxX - 36, y: 60, width: 1, height: 1)
        top.present(sheet, animated: true)
    }
}

private struct ArticleTagPicker: View {
    let tags: EntryTags

    var body: some View {
        TagPickerSheet(names: tags.names, available: tags.available, add: tags.add, remove: tags.remove)
    }
}

private struct InteractivePopEnabler: UIViewControllerRepresentable {
    let onLeave: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.onLeave = onLeave
    }

    final class Controller: UIViewController {
        var onLeave: (() -> Void)?

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            onLeave?()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }
}
