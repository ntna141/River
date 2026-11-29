import AppKit
import RiverCore
import RiverKit
import SwiftUI
import UniformTypeIdentifiers

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let showPicture: (() -> Void)?
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture] = [:]
    @State private var isEditorShown = false

    init(
        library: Library, entry: LibraryEntry, tag: String?, close: @escaping () -> Void, pick: @escaping (String) -> Void,
        showPicture: (() -> Void)?
    ) {
        self.library = library
        self.entry = entry
        self.tag = tag
        self.close = close
        self.pick = pick
        self.showPicture = showPicture
        _draft = State(initialValue: Draft(library: library, id: entry.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(from: entry.from, close: leave) {
                if let showPicture {
                    Button("Screenshot", systemImage: "photo", action: showPicture)
                        .buttonStyle(.quiet)
                }
                if let link = entry.item.link {
                    Button("Copy link", systemImage: "link") { copy(link.absoluteString, saying: "Link copied") }
                        .buttonStyle(.quiet)
                }
                Button("Copy text", systemImage: "square.on.square") { copy(draft.text, saying: "Text copied") }
                    .buttonStyle(.raised)
            }
            if draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else {
                page
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if draft.isLoaded {
                tools
            }
        }
        .task {
            await draft.follow()
        }
        .onDisappear {
            Task { await draft.flush() }
        }
        .task {
            for await _ in await library.updates() {
                await loadPictures()
            }
        }
    }

    private var page: some View {
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(draft).body, title: Bindable(draft).title, isLoaded: draft.isLoaded, tags: entry.tags,
                picked: tag, pictures: pictures, library: library, controller: controller, pick: pick
            ) {
                isEditorShown = true
            }
            if !isEditorShown {
                VStack(alignment: .leading, spacing: 0) {
                    TagChips(tags: entry.tags, picked: tag, pick: pick)
                        .padding(.bottom, 26)
                    Text(entry.title.isEmpty ? "Untitled" : entry.title)
                        .font(.system(size: 28, weight: .bold))
                        .kerning(-0.8)
                        .foregroundStyle(entry.title.isEmpty ? Palette.gray : Palette.ink)
                }
                .frame(maxWidth: 660, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(EdgeInsets(top: 30, leading: 32, bottom: 0, trailing: 32))
                .background(Palette.page)
                .contentShape(.rect)
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 2) {
            ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
            ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { controller.wrap("`") }
            ToolButton(symbol: "link", help: "Link") { controller.link() }
            BarDivider()
            ToolButton(letter: "H", help: "Heading", weight: .regular) { controller.prefix("## ") }
            ToolButton(symbol: "quote.bubble", help: "Quote") { controller.prefix("> ") }
            ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        }
        .padding(5)
        .floating()
        .confirming(toast)
        .padding(.bottom, 20)
    }

    private func loadPictures() async {
        let found = await Self.pictures(of: entry.id, in: library)
        if found != pictures {
            pictures = found
        }
    }

    @concurrent
    private static func pictures(of item: Item.ID, in library: Library) async -> [String: EditorPicture] {
        let files = (try? await library.files(of: item)) ?? []
        return Dictionary(
            files.filter { UTType($0.type)?.conforms(to: .image) == true }
                .map { ($0.name, EditorPicture(file: $0, size: $0.imageShape()?.size)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func leave() {
        Task { await draft.flush() }
        close()
    }

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}

@MainActor
enum Clipboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}
