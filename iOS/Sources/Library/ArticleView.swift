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
            DetailBar(close: { dismiss() }, horizontalPadding: 16) {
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
        .background(InteractivePopEnabler())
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
        HStack(spacing: 8) {
            Button {
                hideKeyboard()
                isAddingTag = true
            } label: {
                Label("Tags", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.body)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add tag")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(TagNames.ordered(tags.names, picked: activeTag), id: \.self) { tag in
                        HStack(spacing: 0) {
                            Button { pick(tag) } label: {
                                Text("#\(tag)")
                                    .padding(.leading, 10)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            Button { tags.remove(tag) } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Palette.gray)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel("Remove \(tag)")
                        }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(Palette.body)
                        .background {
                            Control.shape.fill(Palette.chip).padding(.vertical, 6)
                        }
                    }
                }
            }
        }
        .frame(height: 44)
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
        guard let activeEntry, activeEntry.kind == .screen, let fileID = activeEntry.picture?.file else { return nil }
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
                isEditorShown = true
                if focusTitle && !isAddingTag {
                    controller.focusTitle()
                }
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
                    ToolButton(symbol: "keyboard.chevron.compact.down", help: "Hide keyboard", action: hideKeyboard)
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

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let selected = Set(tags.names)
        let known = Set(tags.available)
        let choices = tags.available + tags.names.filter { !known.contains($0) }
        let name = TagNames.draft(query)

        NavigationStack {
            VStack(spacing: 0) {
                TextField("Find or create tag", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        if !name.isEmpty { toggle(name) }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                List {
                    if !name.isEmpty && !choices.contains(name) {
                        Button("Create #\(name)", systemImage: "plus") { toggle(name) }
                    }
                    ForEach(TagNames.matching(choices, for: query), id: \.self) { tag in
                        Button {
                            toggle(tag)
                        } label: {
                            HStack {
                                Text("#\(tag)")
                                    .foregroundStyle(Palette.ink)
                                Spacer()
                                if selected.contains(tag) {
                                    Image(systemName: "checkmark")
                                }
                            }
                            .contentShape(.rect)
                        }
                        .accessibilityAddTraits(selected.contains(tag) ? .isSelected : [])
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func toggle(_ tag: String) {
        if tags.names.contains(tag) {
            tags.remove(tag)
        } else {
            tags.add(tag)
        }
        query = ""
    }
}

private struct InteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }
}
