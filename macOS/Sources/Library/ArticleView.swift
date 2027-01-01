import RiverDesign
import RiverEditor
import RiverLibrary
import RiverUI
import SwiftUI

struct ArticleView: View {
    enum Chrome {
        case detail(
            back: () -> Void,
            moveToSide: ((LibraryEntry, MarkdownEditor.Controller.Place?) -> Void)?,
            pane: PaneButtons?
        )
        case beside(
            pane: PaneButtons,
            showLibrary: (() -> Void)?
        )

        var pane: PaneButtons? {
            switch self {
            case .detail(_, _, let pane): pane
            case .beside(let pane, _): pane
            }
        }
    }

    static func gutter(in width: CGFloat) -> CGFloat {
        width > 0 && width <= narrow ? 20 : 32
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
    let delete: (Item.ID) async -> Bool
    let openCapture: (() -> Void)?
    private let fallbackDay: String
    @Environment(Toast.self) private var toast
    @Environment(CaptureTour.self) private var tour
    @State private var session: NoteSession
    @State private var width: CGFloat = 0
    @State private var pageFrame = CGRect.zero

    private static let column: CGFloat = 660
    private static let narrow: CGFloat = 600

    init(
        library: Library, entry: LibraryEntry?, loaded: LoadedNote? = nil,
        preparedEditor: PreparedEditor? = nil, initialTag: String? = nil, tag: String?,
        chrome: Chrome, keepsEditor: Bool = false, isEscapeOn: Bool = true, isKey: Bool = true,
        caret: MarkdownEditor.Controller.Place? = nil, focusCount: Int = 0,
        pick: @escaping (String) -> Void,
        delete: @escaping (Item.ID) async -> Bool,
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
        self.delete = delete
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
        case .options, .askingDelete:
            return session.closeOptions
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
                .disabled(isOnTour)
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
                .padding(.leading, gutter)
                .padding(.trailing, chrome.pane?.corner?.inset ?? gutter)
                .disabled(isOnTour)
                page
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pageFrame = $0 }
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
        .overlay { OptionsDismissArea(session) }
        .overlay(alignment: .bottom) {
            if draft.isLoaded && !draft.isGone && isKey {
                tools
                    .disabled(isOnTour)
                    .transition(.bar())
            }
        }
        .animation(.bar, value: isKey)
        .deleteQuestion(session, delete: delete)
        .onChange(of: isKey) {
            if !isKey {
                session.closeOptions()
            }
        }
        .onAppear { note.reportFailures(to: toast) }
        .task { await note.follow() }
        .task { await note.loadSources() }
        .onChange(of: isOnTour ? pageFrame : nil, initial: true) { _, frame in
            if let frame {
                tour.page = frame
            }
        }
        .task(id: isOnTour) { await startWriting() }
    }

    private var isOnTour: Bool {
        tour.writing != nil && note.entry?.id == tour.writing
    }

    private func startWriting() async {
        var last: CGRect?
        while !Task.isCancelled, isOnTour {
            let words = await controller.revealText()
            if words != nil, words == last {
                controller.focus()
                return
            }
            last = words
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private var gutter: CGFloat {
        Self.gutter(in: width)
    }

    private var topBar: some View {
        PageBar(
            chrome: chrome, width: width, gutter: gutter, column: Self.column, isKey: isKey,
            isEscapeOn: isEscapeOn && isKey && session.input == .writing,
            moveToSide: moveToSide, closeHelp: "Close this note"
        ) {
            trail
        } tools: {}
    }

    private var moveToSide: (() -> Void)? {
        guard case .detail(_, let moveToSide?, _) = chrome, let entry = note.entry, !draft.isGone else { return nil }
        return {
            Task {
                await draft.flush()
                moveToSide(entry, await controller.place())
            }
        }
    }

    @ViewBuilder private var trail: some View {
        if let entry = note.entry {
            EntryTrail(entry, sources: note.sources)
        } else {
            Text(fallbackDay)
        }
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
            openCover: isOnTour ? nil : openCapture.map { open in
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
            OptionsButton(session)
                .toolbarGroup()
                .overlay(alignment: .bottomTrailing) {
                    OptionsPanel(session, toast: toast)
                        .fixedSize()
                        .padding(.bottom, Toolbar.barHeight)
                }
        }
        .confirming(toast)
        .padding(.bottom, 20)
    }
}
