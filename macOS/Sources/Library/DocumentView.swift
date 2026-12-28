import AppKit
import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct DocumentView: View {
    private static let side: CGFloat = 320
    private static let footer = 20 + (Toolbar.barHeight - Control.height) / 2
    private static let rowInset: CGFloat = 12
    private static let cardInset: CGFloat = 14
    private static let roomy: CGFloat = 860

    let session: CaptureSession
    let tag: String?
    let chrome: ArticleView.Chrome
    let isKey: Bool
    let focusCount: Int
    let isEscapeOn: Bool
    let pick: (String) -> Void
    let delete: (Item.ID) async -> Bool
    @Environment(Toast.self) private var toast
    @State private var size = CGSize.zero
    @State private var isFinding = false
    @FocusState private var focus: CaptureField?

    init(
        _ session: CaptureSession, tag: String?, chrome: ArticleView.Chrome, isKey: Bool, focusCount: Int = 0,
        isEscapeOn: Bool, pick: @escaping (String) -> Void, delete: @escaping (Item.ID) async -> Bool
    ) {
        self.session = session
        self.tag = tag
        self.chrome = chrome
        self.isKey = isKey
        self.focusCount = focusCount
        self.isEscapeOn = isEscapeOn
        self.pick = pick
        self.delete = delete
    }

    private var entry: LibraryEntry { session.entry }

    private var isSplit: Bool {
        chrome.pane != nil
    }

    private var hasNotesBelow: Bool {
        isSplit || size.width < Self.roomy
    }

    private var gutter: CGFloat {
        chrome.pane?.corner?.inset ?? ArticleView.gutter(in: size.width)
    }

    private var notesHeight: CGFloat {
        min(max(size.height * 0.34, 220), 340)
    }

    private var escape: (() -> Void)? {
        guard isEscapeOn, isKey, !session.isAddingTag else { return nil }
        if session.isUsingOptions { return session.closeOptions }
        if isFinding { return { withAnimation(.bar) { isFinding = false } } }
        if case .detail(let back, _, _) = chrome { return back }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if session.draft.isGone {
                ContentUnavailableView("This document is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else if hasNotesBelow {
                VStack(spacing: 0) {
                    pages
                    line.frame(height: 1)
                    notesBelow
                        .frame(height: session.showsNotes ? notesHeight : Control.height + Self.rowInset * 2, alignment: .top)
                        .clipped()
                }
            } else {
                HStack(spacing: 0) {
                    pages
                    line.frame(width: 1)
                    notesBeside
                        .frame(width: Self.side)
                }
            }
        }
        .overlay { options }
        .deleteQuestion(session, delete: delete)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .background(Palette.page.ignoresSafeArea())
        .background(EscapeKey(isEnabled: escape != nil) { escape?() })
        .onChange(of: focusCount) { session.reader?.focus() }
        .onChange(of: isKey) {
            if !isKey {
                session.closeOptions()
            }
        }
        .onChange(of: session.isAddingTag) { _, adding in
            if adding {
                focus = nil
            }
        }
        .task { await session.follow() }
    }

    private var bar: some View {
        PageBar(
            chrome: chrome, width: size.width, gutter: gutter, column: .infinity, isKey: isKey,
            isEscapeOn: isEscapeOn && isKey && !isFinding && !session.isUsingOptions && !session.isAddingTag,
            moveToSide: moveToSide, closeHelp: "Close this document"
        ) {
            EntryTrail(entry, showsLink: false)
        } tools: {
            if session.prepared.canToggle, !session.draft.isGone {
                Button(session.showsText ? "Show document" : "Show text", systemImage: session.showsText ? "doc" : "text.alignleft") {
                    isFinding = false
                    session.showsText.toggle()
                }
                .buttonStyle(.icon)
                .help(session.showsText ? "Show the document" : "Show only its text")
            }
        }
    }

    private var notesButton: some View {
        Button(session.showsNotes ? "Hide notes" : "Show notes", systemImage: session.showsNotes ? "chevron.down" : "chevron.up") {
            session.closeOptions()
            focus = nil
            withAnimation(.smooth(duration: 0.26)) { session.showsNotes.toggle() }
        }
        .buttonStyle(.icon)
        .help(session.showsNotes ? "Hide notes" : "Show notes")
    }

    private var moveToSide: (() -> Void)? {
        guard case .detail(_, let moveToSide?, _) = chrome, !session.draft.isGone else { return nil }
        return {
            Task {
                await session.draft.flush()
                moveToSide(entry, nil)
            }
        }
    }

    @ViewBuilder private var pages: some View {
        if session.showsText {
            CapturedPage(session, margin: 28) {
                HStack(spacing: 8) {
                    CreateNoteButton(session)
                }
                .padding(EdgeInsets(top: 4, leading: 28, bottom: Self.cardInset, trailing: 20))
            }
            .frame(maxWidth: CapturedNote.column + 56, maxHeight: .infinity)
            .padding(cardMargin)
            .frame(maxWidth: .infinity)
        } else if let file = session.prepared.opened {
            if file.isPDF {
                DocumentPages(session, margin: gutter, isKey: isKey, isFinding: $isFinding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FileView(file: file, match: entry.match)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.edge))
                    .padding(cardMargin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var cardMargin: EdgeInsets {
        EdgeInsets(top: 0, leading: gutter, bottom: Self.footer - Self.cardInset, trailing: gutter)
    }

    private var line: some View {
        Rectangle().fill(Palette.line)
    }

    private var notesBeside: some View {
        VStack(alignment: .leading, spacing: 0) {
            CaptureTitle(session, focus: $focus)
                .frame(minHeight: Control.height)
            facts
                .padding(.top, 10)
            CaptureNotes(session, focus: $focus)
                .frame(maxHeight: .infinity)
                .padding(.top, 24)
            HStack(spacing: 8) {
                fileButtons
                Spacer(minLength: 0)
                EditorButton(session)
            }
            .padding(.top, 16)
        }
        .padding(EdgeInsets(top: 0, leading: 24, bottom: Self.footer, trailing: gutter))
    }

    private var notesBelow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                CaptureTitle(session, focus: $focus)
                    .frame(minHeight: Control.height)
                    .lineLimit(session.showsNotes ? 3 : 1)
                Spacer(minLength: 8)
                if session.showsNotes {
                    Group {
                        fileButtons
                        EditorButton(session)
                    }
                    .transition(.opacity)
                }
                notesButton
            }
            if session.showsNotes {
                VStack(alignment: .leading, spacing: 0) {
                    facts
                        .padding(.top, 8)
                    CaptureNotes(session, focus: $focus)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 16)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, Self.rowInset)
    }

    private var facts: some View {
        ItemFacts(
            library: session.library, entry: entry, tags: session.note.tags, picked: tag,
            isAddingTag: Bindable(session).isAddingTag, pick: pick
        )
    }

    @ViewBuilder private var fileButtons: some View {
        OptionsButton(session, in: .sheet)
        if let file = session.prepared.opened {
            Button("Open file", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(file.url) }
                .buttonStyle(.icon)
                .help("Open a copy in its own app")
        }
    }

    private var options: some View {
        OptionsDismissArea(session)
            .overlay(alignment: .bottomTrailing) {
                OptionsPanel(session, toast: toast, edge: hasNotesBelow ? .trailing : .leading)
                    .frame(width: Self.side - gutter - 24, alignment: hasNotesBelow ? .trailing : .leading)
                    .confirming(toast)
                    .padding(.bottom, hasNotesBelow ? notesHeight - 8 : Self.footer + Control.height)
                    .padding(.trailing, gutter)
            }
    }
}
