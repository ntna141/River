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
    let turn: (Item.Kind) -> Void
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: FileInfo] = [:]
    @State private var isEditorShown = false

    init(
        library: Library, entry: LibraryEntry, tag: String?, close: @escaping () -> Void, pick: @escaping (String) -> Void,
        turn: @escaping (Item.Kind) -> Void
    ) {
        self.library = library
        self.entry = entry
        self.tag = tag
        self.close = close
        self.pick = pick
        self.turn = turn
        _draft = State(initialValue: Draft(library: library, id: entry.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(from: entry.from, close: leave) {
                if entry.picture != nil {
                    Button("Show as image", action: showAsImage)
                        .buttonStyle(.quiet)
                }
                if let link = entry.item.link {
                    Button("Copy link") { copy(link.absoluteString, saying: "Link copied") }
                        .buttonStyle(.quiet)
                }
                Button("Copy with source") { copy(withSource, saying: "Copied with source") }
                    .buttonStyle(.quiet)
                Button("Copy") { copy(draft.text, saying: "Copied") }
                    .buttonStyle(.pill)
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
            ToolButton(symbol: "bold", help: "Bold") { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
            ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { controller.wrap("`") }
            ToolButton(symbol: "link", help: "Link") { controller.link() }
            BarDivider()
            ToolButton(symbol: "H", help: "Heading") { controller.prefix("## ") }
            ToolButton(symbol: "text.quote", help: "Quote") { controller.prefix("> ") }
            ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        }
        .padding(4)
        .floating()
        .hiddenWhileToasting(toast)
        .padding(.bottom, 20)
    }

    private var withSource: String {
        ([draft.text, "", entry.title] + (entry.item.link.map { [$0.absoluteString] } ?? [])).joined(separator: "\n")
    }

    private func loadPictures() async {
        let files = (try? await library.files(of: entry.id)) ?? []
        let found = Dictionary(
            files.filter { UTType($0.type)?.conforms(to: .image) == true }.map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        if found != pictures {
            pictures = found
        }
    }

    private func leave() {
        Task { await draft.flush() }
        close()
    }

    private func showAsImage() {
        Task {
            await draft.flush()
            turn(.picture)
        }
    }

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}

struct TitleField: View {
    let draft: Draft
    let shown: String
    let size: CGFloat
    var next: () -> Void = {}

    var body: some View {
        Group {
            if draft.isLoaded {
                TextField("Untitled", text: Bindable(draft).title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .onSubmit(next)
            } else {
                Text(shown)
            }
        }
        .font(.system(size: size, weight: .bold))
        .kerning(-0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ToolButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BarIcon(symbol: symbol)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct BarIcon: View {
    let symbol: String
    @State private var isHovered = false

    var body: some View {
        Group {
            if symbol.count == 1 {
                Text(symbol)
            } else {
                Image(systemName: symbol)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(isHovered ? Palette.ink : Palette.gray)
        .frame(width: 34, height: 30)
        .background(isHovered ? Palette.chip : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }
}

struct BarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.faint)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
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
