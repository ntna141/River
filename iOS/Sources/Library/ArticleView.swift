import RiverDesign
import RiverEditor
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct ArticleView: View {
    let library: Library
    let activeTag: String?
    let focusTitle: Bool
    let pick: (String) -> Void
    let delete: (Item.ID) async -> Bool
    private let fallbackDay: String

    @Environment(\.dismiss) private var dismiss
    @Environment(Toast.self) private var toast
    @State private var session: NoteSession

    init(
        library: Library,
        entry: LibraryEntry?,
        initialTag: String? = nil,
        activeTag: String?,
        focusTitle: Bool = false,
        pick: @escaping (String) -> Void,
        delete: @escaping (Item.ID) async -> Bool
    ) {
        self.library = library
        self.activeTag = activeTag
        self.focusTitle = focusTitle
        self.pick = pick
        self.delete = delete
        self.fallbackDay = Date().formatted(.dateTime.hour().minute())
        let note = if let entry {
            OpenNote(store: library, entry: entry)
        } else {
            OpenNote(store: library, initialTags: initialTag.map { [$0] } ?? [])
        }
        _session = State(initialValue: NoteSession(note))
    }

    private var note: OpenNote { session.note }
    private var draft: Draft { session.note.draft }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                DetailBar(close: {
                    session.leave()
                    dismiss()
                }, horizontalPadding: 16) {
                    trail
                } actions: {
                    Button("Find in note", systemImage: "magnifyingglass", action: session.toggleFind)
                        .buttonStyle(.icon(isFilled: session.isFinding))
                        .disabled(!session.canFind)
                }

                if draft.isGone {
                    ContentUnavailableView("This note is gone", systemImage: "trash")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TagList(note.tags, picked: activeTag, isAdding: $session.isAddingTag) { tag in
                        session.leave()
                        pick(tag)
                    }
                    .padding(.horizontal, 20)
                    NotePage(session, joinsTitle: focusTitle, library: library) { isFirst in
                        if focusTitle && isFirst && session.input == .writing {
                            session.controller.focusTitle()
                        }
                    }
                }
            }
            .ignoresSafeArea(.all, edges: .bottom)

            OptionsDismissArea(session)

            if draft.isLoaded && !draft.isGone {
                EditorTools(session: session, toast: toast)
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .deleteQuestion(session, delete: delete)
        .background(InteractivePopEnabler(onLeave: session.leave))
        .onAppear {
            session.comeBack()
            note.reportFailures(to: toast)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await note.follow() }
        .task { await note.loadSources() }
    }

    private var trail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let entry = note.entry {
                EntryTrail(entry, sources: note.sources)
            } else {
                Text(fallbackDay)
            }
        }
    }
}

private struct EditorTools: View {
    let session: NoteSession
    let toast: Toast

    var body: some View {
        ZStack {
            if session.isFinding {
                NoteFindBar(controller: session.controller, text: session.note.draft.text, close: session.closeFind)
                    .transition(.bar())
            } else {
                HStack(spacing: Toolbar.gap) {
                    FormattingToolbar(controller: session.controller)
                    KeyboardActionButton(session: session)
                        .toolbarGroup()
                }
                .transition(.bar())
            }
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .docked {
            OptionsPanel(session, toast: toast)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
        }
    }
}

private struct KeyboardActionButton: View {
    let session: NoteSession
    @State private var isKeyboardUp = false

    var body: some View {
        Group {
            if isKeyboardUp {
                ToolButton(symbol: "keyboard.chevron.compact.down", help: "Hide keyboard", action: session.controller.endEditing)
            } else {
                OptionsButton(session)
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
