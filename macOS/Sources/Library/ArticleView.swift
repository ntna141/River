import AppKit
import RiverKit
import SwiftUI
import UniformTypeIdentifiers

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    @Environment(Toast.self) private var toast
    @State private var text = ""
    @State private var saved = ""
    @State private var editing: Editing?
    @State private var controller = MarkdownEditor.Controller()
    @State private var isGone = false
    @State private var pictures: [String: NSImage] = [:]

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(from: entry.from, close: leave) {
                if let link = entry.item.link {
                    Button("Copy link") { copy(link.absoluteString, saying: "Link copied") }
                        .buttonStyle(.quiet)
                }
                Button("Copy with source") { copy(withSource, saying: "Copied with source") }
                    .buttonStyle(.quiet)
                Button("Copy") { copy(text, saying: "Copied") }
                    .buttonStyle(.pill)
            }
            if isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else {
                page
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if editing != nil {
                tools
            }
        }
        .task {
            await follow()
        }
        .task {
            await loadPictures()
        }
        .task(id: text) {
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled {
                await save()
            }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TagChips(tags: entry.tags, picked: tag, pick: pick)
                    .padding(.bottom, 26)
                if showsTitle {
                    Text(entry.title)
                        .font(.system(size: 28, weight: .bold))
                        .kerning(-0.8)
                        .padding(.bottom, 14)
                }
                if editing != nil {
                    MarkdownEditor(text: $text, pictures: pictures, controller: controller)
                }
            }
            .frame(maxWidth: 660, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 30, leading: 32, bottom: 120, trailing: 32))
        }
        .scrollIndicators(.hidden)
    }

    private var tools: some View {
        HStack(spacing: 2) {
            ToolButton(symbol: "bold", help: "Bold") { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
            ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { controller.wrap("`") }
            ToolButton(symbol: "link", help: "Link") { controller.link() }
            Rectangle()
                .fill(Palette.faint)
                .frame(width: 1, height: 16)
                .padding(.horizontal, 4)
            ToolButton(symbol: "H", help: "Heading") { controller.prefix("## ") }
            ToolButton(symbol: "text.quote", help: "Quote") { controller.prefix("> ") }
            ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        }
        .padding(4)
        .floating()
        .padding(.bottom, 20)
    }

    private var showsTitle: Bool {
        guard editing != nil else { return false }
        let first = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return Plain.text(first) != entry.title
    }

    private var withSource: String {
        ([text, "", entry.title] + (entry.item.link.map { [$0.absoluteString] } ?? [])).joined(separator: "\n")
    }

    private func follow() async {
        do {
            while !Task.isCancelled {
                let editing = try await library.edit(entry.id)
                let current = await editing.text
                if text == saved {
                    text = current
                }
                saved = current
                self.editing = editing
                for await _ in await editing.changes() where text == saved {
                    break
                }
                await save()
            }
        } catch {
            isGone = true
        }
    }

    private func loadPictures() async {
        let files = (try? await library.files(of: entry.id)) ?? []
        for file in files where UTType(file.type)?.conforms(to: .image) == true {
            if let image = try? await library.thumbnail(of: file.id, maxSide: 1600) {
                pictures[file.name] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
            }
        }
    }

    private func save() async {
        guard let editing, text != saved else { return }
        let sent = text
        if let merged = try? await editing.save(sent) {
            if text == sent {
                text = merged
            }
            saved = merged
        }
    }

    private func leave() {
        if let editing, text != saved {
            let text = text
            Task { try? await editing.save(text) }
        }
        close()
    }

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}

private struct ToolButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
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
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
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
