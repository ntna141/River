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

    let library: Library
    let tag: String?
    let chrome: Chrome
    let keepsEditor: Bool
    let isEscapeOn: Bool
    let isKey: Bool
    let pick: (String) -> Void
    let caret: MarkdownEditor.Controller.Place?
    let focusCount: Int
    let openCapture: (() -> Void)?
    private let fallbackDay: String
    @Environment(Toast.self) private var toast
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing
    @State private var session: NoteSession
    @State private var width: CGFloat = 0

    private static let column: CGFloat = 660
    private static let narrow: CGFloat = 600

    init(
        library: Library, entry: LibraryEntry?, loaded: LoadedNote? = nil,
        preparedEditor: PreparedEditor? = nil, initialTag: String? = nil, tag: String?,
        chrome: Chrome, keepsEditor: Bool = false, isEscapeOn: Bool = true, isKey: Bool = true,
        caret: MarkdownEditor.Controller.Place? = nil, focusCount: Int = 0,
        pick: @escaping (String) -> Void,
        onCreated: ((LibraryEntry) -> Void)? = nil,
        openCapture: (() -> Void)? = nil
    ) {
        self.library = library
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
        let note = if let loaded {
            OpenNote(store: library, loaded: loaded)
        } else if let entry {
            OpenNote(store: library, entry: entry)
        } else {
            OpenNote(store: library, initialTags: initialTag.map { [$0] } ?? [], onCreated: onCreated)
        }
        _session = State(initialValue: NoteSession(note, prepared: preparedEditor))
    }

    private var note: OpenNote { session.note }
    private var draft: Draft { session.note.draft }
    private var controller: MarkdownEditor.Controller { session.controller }

    private var escapeAction: (() -> Void)? {
        guard isEscapeOn && isKey && !controller.isMenuOpen else { return nil }
        switch session.input {
        case .finding:
            return session.closeFind
        case .sharing:
            return session.closeSharing
        case .addingTag:
            return nil
        case .writing:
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
                    if session.isFinding {
                        NoteFindBar(controller: controller, text: draft.text, isKey: isKey, close: session.closeFind)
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
        .overlay { ShareDismissArea(session) }
        .overlay(alignment: .bottom) {
            if draft.isLoaded && !draft.isGone && isKey {
                tools
                    .transition(.bar())
            }
        }
        .animation(.bar, value: isKey)
        .onChange(of: isKey) {
            if !isKey {
                session.closeSharing()
            }
        }
        .onAppear { note.reportFailures(to: toast) }
        .task { await note.follow() }
        .task { await note.loadSources() }
    }

    private var gutter: CGFloat {
        width > 0 && width <= Self.narrow ? 20 : 32
    }

    @ViewBuilder private var topBar: some View {
        switch chrome {
        case .detail(let back, let moveToSide, let closePane):
            DetailBar(
                close: back,
                isEscapeOn: isEscapeOn && isKey && session.input == .writing,
                isBackOn: isKey,
                horizontalPadding: gutter
            ) {
                trail
            } actions: {
                if let moveToSide, let entry = note.entry, !draft.isGone {
                    Button("Open library beside", systemImage: librarySide.panelSymbol) {
                        Task {
                            await draft.flush()
                            moveToSide(entry, await controller.place())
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
        if let entry = note.entry {
            EntryTrail(entry, sources: note.sources)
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
            TagList(note.tags, picked: tag, isAdding: $session.isAddingTag, pick: pick)
            Button("Find in note", systemImage: "magnifyingglass", action: session.toggleFind)
                .buttonStyle(.icon(isFilled: session.isFinding, size: 24))
                .keyboardShortcut(isKey ? KeyboardShortcut("f") : nil)
                .help(session.isFinding ? "Close Find (⌘F)" : "Find in note (⌘F)")
                .disabled(!isEscapeOn || !session.canFind)
        }
    }

    private var page: some View {
        NotePage(
            session, library: library,
            openCover: openCapture.map { open in
                {
                    Task {
                        await draft.flush()
                        open()
                    }
                }
            }
        ) { _ in
            if keepsEditor {
                controller.keepOpen()
                if let caret {
                    controller.focus(at: caret)
                }
            }
        }
    }

    private var tools: some View {
        HStack(spacing: Toolbar.gap) {
            FormattingToolbar(controller: controller)
            ShareButton(session)
                .toolbarGroup()
                .overlay(alignment: .bottomTrailing) {
                    SharePanel(session, toast: toast)
                        .fixedSize()
                        .padding(.bottom, Toolbar.barHeight)
                }
        }
        .confirming(toast)
        .padding(.bottom, 20)
    }
}
