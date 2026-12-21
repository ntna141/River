import RiverCore
import RiverKit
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
    @State private var isKeyboardUp = false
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
        VStack(spacing: 0) {
            DetailBar(close: {
                leaveEditor()
                dismiss()
            }, horizontalPadding: 16) {
                trail
            } actions: {
                if draft.isLoaded && !draft.isGone && !draft.text.isEmpty {
                    ShareLink(item: draft.text) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.icon(isFilled: false))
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
        .background(Palette.page.ignoresSafeArea())
        .background(InteractivePopEnabler(onLeave: leaveEditor))
        .onAppear { isLeaving = false }
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if draft.isLoaded && !draft.isGone {
                tools
            }
        }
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
            MarkdownEditor(
                text: Bindable(draft).body,
                title: Bindable(draft).title,
                isLoaded: draft.isLoaded,
                arePicturesLoaded: arePicturesLoaded,
                pictures: pictures,
                coverPicture: coverPicture,
                library: library,
                controller: controller,
                prepared: nil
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
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var tools: some View {
        HStack(spacing: Toolbar.gap) {
            FormattingToolbar(controller: controller)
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
            .toolbarGroup()
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .docked()
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardUp = false
        }
    }

    private func leaveEditor() {
        isLeaving = true
        controller.endEditing()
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
