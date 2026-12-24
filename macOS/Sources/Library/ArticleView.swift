import RiverDesign
import RiverEditor
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
import SwiftUI

struct ArticleView: View {
    enum Chrome {
        case detail(
            back: () -> Void,
            moveToSide: ((LibraryEntry, MarkdownEditor.Controller.Place?) -> Void)?,
            closePane: (() -> Void)?
        )
        case beside(
            close: () -> Void,
            showLibrary: (() -> Void)?
        )
    }

    private enum InputMode {
        case editor
        case addingTag
        case finding
    }

    let library: Library
    let entry: LibraryEntry?
    let initialTags: [String]
    let tag: String?
    let chrome: Chrome
    let keepsEditor: Bool
    let isEscapeOn: Bool
    let isKey: Bool
    let pick: (String) -> Void
    let caret: MarkdownEditor.Controller.Place?
    let focusCount: Int
    let openCapture: (() -> Void)?
    private let preparedEditor: PreparedEditor?
    private let fallbackDay: String
    @Environment(Toast.self) private var toast
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing
    @State private var draft: Draft
    @State private var width: CGFloat = 0
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture]
    @State private var arePicturesLoaded: Bool
    @State private var isEditorShown: Bool
    @State private var inputMode: InputMode = .editor
    @State private var sources: [SourceLink] = []

    private static let column: CGFloat = 660
    private static let narrow: CGFloat = 600

    init(
        library: Library, entry: LibraryEntry?, prepared: PreparedArticle? = nil,
        preparedEditor: PreparedEditor? = nil, initialTag: String? = nil, tag: String?,
        chrome: Chrome, keepsEditor: Bool = false, isEscapeOn: Bool = true, isKey: Bool = true,
        caret: MarkdownEditor.Controller.Place? = nil, focusCount: Int = 0,
        pick: @escaping (String) -> Void,
        onCreated: ((LibraryEntry) -> Void)? = nil,
        openCapture: (() -> Void)? = nil
    ) {
        self.library = library
        self.entry = entry
        let initialTags = entry?.topics ?? (initialTag.map { [$0] } ?? [])
        self.initialTags = initialTags
        self.tag = tag
        self.chrome = chrome
        self.keepsEditor = keepsEditor
        self.isEscapeOn = isEscapeOn
        self.isKey = isKey
        self.pick = pick
        self.caret = caret
        self.focusCount = focusCount
        self.openCapture = openCapture
        self.fallbackDay = Date().formatted(.dateTime.hour().minute())
        if let prepared {
            self.preparedEditor = prepared.editor
            _draft = State(initialValue: Draft(
                library: library, id: prepared.entry.id, initial: prepared.initial, isGone: prepared.isGone
            ))
            _pictures = State(initialValue: prepared.pictures)
            _arePicturesLoaded = State(initialValue: true)
            _isEditorShown = State(initialValue: prepared.editor != nil)
        } else if let entry {
            self.preparedEditor = preparedEditor
            _draft = State(initialValue: Draft(library: library, id: entry.id))
            _pictures = State(initialValue: [:])
            _arePicturesLoaded = State(initialValue: false)
            _isEditorShown = State(initialValue: false)
        } else {
            self.preparedEditor = preparedEditor
            _draft = State(initialValue: Draft(library: library, initialTags: initialTags, onCreated: onCreated))
            _pictures = State(initialValue: [:])
            _arePicturesLoaded = State(initialValue: true)
            _isEditorShown = State(initialValue: preparedEditor != nil)
        }
    }

    private var activeEntry: LibraryEntry? {
        entry ?? draft.createdEntry
    }

    private var isAddingTagBinding: Binding<Bool> {
        Binding(
            get: { inputMode == .addingTag },
            set: { adding in
                if adding {
                    if inputMode == .finding {
                        controller.endFind()
                    }
                    inputMode = .addingTag
                } else if inputMode == .addingTag {
                    inputMode = .editor
                }
            }
        )
    }

    private var escapeAction: (() -> Void)? {
        guard isEscapeOn && isKey && !controller.isMenuOpen else { return nil }
        switch inputMode {
        case .finding:
            return closeFind
        case .addingTag:
            return nil
        case .editor:
            switch chrome {
            case .detail(let back, _, _):
                return back
            case .beside:
                return nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    noteHeader
                    if inputMode == .finding {
                        NoteFindBar(controller: controller, text: draft.text, isKey: isKey, close: closeFind)
                            .transition(.bar(from: .top))
                    }
                }
                .frame(maxWidth: Self.column, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, gutter)
                page
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: focusCount) {
            controller.focus()
        }
        .background(Palette.page.ignoresSafeArea())
        .background(
            EscapeKey(
                isEnabled: escapeAction != nil,
                action: { escapeAction?() }
            )
        )
        .overlay(alignment: .bottom) {
            if draft.isLoaded && !draft.isGone && isKey {
                tools
                    .transition(.bar())
            }
        }
        .animation(.bar, value: isKey)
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

    private var gutter: CGFloat {
        width > 0 && width <= Self.narrow ? 20 : 32
    }

    @ViewBuilder private var topBar: some View {
        switch chrome {
        case .detail(let back, let moveToSide, let closePane):
            DetailBar(
                close: back,
                isEscapeOn: isEscapeOn && isKey && inputMode == .editor,
                isBackOn: isKey,
                horizontalPadding: gutter
            ) {
                trail
            } actions: {
                if let moveToSide, let activeEntry, !draft.isGone {
                    Button("Open library beside", systemImage: librarySide.panelSymbol) {
                        Task {
                            await draft.flush()
                            moveToSide(activeEntry, await controller.place())
                        }
                    }
                    .buttonStyle(.icon)
                    .keyboardShortcut(isKey ? KeyboardShortcut("\\") : nil)
                    .help("Open library on the \(librarySide.title.lowercased()) (⌘\\)")
                }
                if let closePane {
                    PaneGrip()
                    Button("Close", systemImage: "xmark", action: closePane)
                        .buttonStyle(.icon)
                        .help("Close this pane")
                }
            }
        case .beside(let close, let showLibrary):
            besideBar(close: close, showLibrary: showLibrary)
        }
    }

    @ViewBuilder private var trail: some View {
        if let activeEntry {
            EntryTrail(entry: activeEntry, sources: sources)
        } else {
            Text(fallbackDay)
        }
    }

    @ViewBuilder private func besideBar(close: @escaping () -> Void, showLibrary: (() -> Void)?) -> some View {
        if let showLibrary {
            HStack(spacing: 8) {
                if librarySide == .leading {
                    libraryButton(showLibrary)
                }
                trail
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .padding(.leading, librarySide == .leading ? 5 : 0)
                Spacer(minLength: 12)
                if librarySide == .trailing {
                    libraryButton(showLibrary)
                }
                PaneGrip()
                Button("Close", systemImage: "xmark", action: close)
                    .buttonStyle(.icon)
                    .help("Close this note")
            }
            .padding(EdgeInsets(top: 16, leading: gutter, bottom: 12, trailing: gutter))
        } else {
            let spare = max(0, (width - gutter * 2 - Self.column) / 2)
            trail
                .font(.system(size: 12))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
                .padding(.trailing, max(0, Control.height * 2 + 20 - spare))
                .frame(maxWidth: Self.column, minHeight: Control.height, alignment: .leading)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 8) {
                        PaneGrip()
                        Button("Close", systemImage: "xmark", action: close)
                            .buttonStyle(.icon)
                            .help("Close this note")
                    }
                }
                .padding(EdgeInsets(top: 16, leading: gutter, bottom: 12, trailing: gutter))
        }
    }

    private func libraryButton(_ showLibrary: @escaping () -> Void) -> some View {
        Button("Library", systemImage: librarySide.sidebarSymbol, action: showLibrary)
            .buttonStyle(.soft)
            .help("Show library")
    }

    private var noteHeader: some View {
        HStack(spacing: 8) {
            TagStrip(
                library: library, draft: draft, initialTags: initialTags,
                picked: tag, isAdding: isAddingTagBinding, pick: pick
            )
            Button("Find in note", systemImage: "magnifyingglass") {
                if inputMode == .finding {
                    closeFind()
                } else {
                    withAnimation(.bar) { inputMode = .finding }
                }
            }
            .buttonStyle(.icon(isFilled: inputMode == .finding, size: 24))
            .keyboardShortcut(isKey ? KeyboardShortcut("f") : nil)
            .help(inputMode == .finding ? "Close Find (⌘F)" : "Find in note (⌘F)")
            .disabled(!isEscapeOn || !isEditorShown)
        }
    }

    private func closeFind() {
        withAnimation(.bar) { inputMode = .editor }
        controller.endFind()
    }

    private var coverPicture: String? {
        guard let entry = activeEntry, entry.kind.isCapture, let fileID = entry.picture?.file else { return nil }
        return pictures.first { $0.value.file.id == fileID }?.key
    }

    private var page: some View {
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(draft).body, title: Bindable(draft).title, isLoaded: draft.isLoaded,
                arePicturesLoaded: arePicturesLoaded, pictures: pictures,
                coverPicture: coverPicture,
                openCover: openCapture.map { open in
                    {
                        Task {
                            await draft.flush()
                            open()
                        }
                    }
                },
                library: library, addPicture: addPicture, controller: controller, prepared: preparedEditor
            ) {
                isEditorShown = true
                if keepsEditor {
                    controller.keepOpen()
                    if let caret {
                        controller.focus(at: caret)
                    }
                }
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

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}
