import RiverCore
import RiverKit
import SwiftUI

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry?
    let initialTags: [String]
    let tag: String?
    let isEscapeOn: Bool
    let close: () -> Void
    let pick: (String) -> Void
    let openScreenshot: (() -> Void)?
    private let preparedWebView: EditorWebView?
    private let fallbackDay: String
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture]
    @State private var arePicturesLoaded: Bool
    @State private var isEditorShown: Bool
    @State private var isAddingTag = false
    @State private var isFindOpen = false
    @State private var sources: [SourceLink] = []

    private static let column: CGFloat = 660

    init(
        library: Library, entry: LibraryEntry?, prepared: PreparedArticle? = nil,
        preparedWebView: EditorWebView? = nil, initialTag: String? = nil, tag: String?,
        isEscapeOn: Bool = true, close: @escaping () -> Void, pick: @escaping (String) -> Void,
        onCreated: ((LibraryEntry) -> Void)? = nil,
        openScreenshot: (() -> Void)? = nil
    ) {
        self.library = library
        self.entry = entry
        let initialTags = entry?.topics ?? (initialTag.map { [$0] } ?? [])
        self.initialTags = initialTags
        self.tag = tag
        self.isEscapeOn = isEscapeOn
        self.close = close
        self.pick = pick
        self.openScreenshot = openScreenshot
        self.fallbackDay = Date().formatted(.dateTime.hour().minute())
        if let prepared {
            self.preparedWebView = prepared.webView
            _draft = State(initialValue: Draft(
                library: library, id: prepared.entry.id, initial: prepared.initial, isGone: prepared.isGone
            ))
            _pictures = State(initialValue: prepared.pictures)
            _arePicturesLoaded = State(initialValue: true)
            _isEditorShown = State(initialValue: prepared.webView != nil)
        } else if let entry {
            self.preparedWebView = preparedWebView
            _draft = State(initialValue: Draft(library: library, id: entry.id))
            _pictures = State(initialValue: [:])
            _arePicturesLoaded = State(initialValue: false)
            _isEditorShown = State(initialValue: false)
        } else {
            self.preparedWebView = preparedWebView
            _draft = State(initialValue: Draft(library: library, initialTags: initialTags, onCreated: onCreated))
            _pictures = State(initialValue: [:])
            _arePicturesLoaded = State(initialValue: true)
            _isEditorShown = State(initialValue: preparedWebView != nil)
        }
    }

    private var activeEntry: LibraryEntry? {
        entry ?? draft.createdEntry
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(close: close, isEscapeOn: isEscapeOn && !isAddingTag && !isFindOpen) {
                if let activeEntry {
                    EntryTrail(entry: activeEntry, sources: sources)
                } else {
                    Text(fallbackDay)
                }
            } actions: {
                EmptyView()
            }
            if draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    noteHeader
                    if isFindOpen {
                        NoteFindBar(controller: controller, text: draft.text, close: closeFind)
                            .transition(.bar(from: .top))
                    }
                }
                .frame(maxWidth: Self.column, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 6)
                page
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .background(EscapeKey(isEnabled: isEscapeOn && !isAddingTag, action: isFindOpen ? closeFind : close))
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
            var isFirst = arePicturesLoaded
            for await _ in await library.updates() {
                if isFirst {
                    isFirst = false
                    continue
                }
                await loadPictures()
            }
        }
    }

    private var noteHeader: some View {
        HStack(spacing: 8) {
            TagStrip(
                library: library, draft: draft, initialTags: initialTags,
                picked: tag, isAdding: $isAddingTag, pick: pick
            )
            Button("Find in note", systemImage: "magnifyingglass") {
                if isFindOpen {
                    closeFind()
                } else {
                    isAddingTag = false
                    withAnimation(.bar) { isFindOpen = true }
                }
            }
            .buttonStyle(.icon(isFilled: isFindOpen, size: 24))
            .keyboardShortcut("f")
            .help(isFindOpen ? "Close Find (⌘F)" : "Find in note (⌘F)")
            .disabled(!isEscapeOn || !isEditorShown)
        }
    }

    private func closeFind() {
        withAnimation(.bar) { isFindOpen = false }
        controller.endFind()
    }

    private var coverPicture: String? {
        guard let entry = activeEntry, entry.kind == .screen, let fileID = entry.picture?.file else { return nil }
        return pictures.first { $0.value.file.id == fileID }?.key
    }

    private var page: some View {
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(draft).body, title: Bindable(draft).title, isLoaded: draft.isLoaded,
                arePicturesLoaded: arePicturesLoaded, pictures: pictures,
                coverPicture: coverPicture,
                openCover: openScreenshot.map { open in
                    {
                        Task {
                            await draft.flush()
                            open()
                        }
                    }
                },
                library: library, controller: controller, prepared: preparedWebView
            ) {
                isEditorShown = true
            }
            if !isEditorShown {
                Palette.page
            }
        }
    }

    private var tools: some View {
        HStack(spacing: Toolbar.gap) {
            FormattingToolbar(controller: controller)
            ToolButton(symbol: "square.on.square", help: "Copy text") { copy(draft.text, saying: "Text copied") }
                .toolbarGroup()
        }
        .confirming(toast)
        .padding(.bottom, 20)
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

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}
