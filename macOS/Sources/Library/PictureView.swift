import AppKit
import RiverKit
import SwiftUI
import UniformTypeIdentifiers

struct PictureView: View {
    let library: Library
    let entry: LibraryEntry
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let open: (LibraryEntry) -> Void
    @Environment(Toast.self) private var toast
    @State private var image: CGImage?
    @State private var file: FileInfo?
    @State private var text = ""
    @State private var isActualSize = false

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(from: entry.from, close: close) {
                Button("Turn into note", action: turnIntoNote)
                    .buttonStyle(.quiet)
                if let link = entry.item.link {
                    Button("Copy image", action: copyImage)
                        .buttonStyle(.quiet)
                    Button("Copy link") {
                        Clipboard.copy(link.absoluteString)
                        toast.show("Link copied")
                    }
                    .buttonStyle(.pill)
                } else {
                    Button("Copy image", action: copyImage)
                        .buttonStyle(.pill)
                }
            }
            GeometryReader { area in
                if entry.isTall {
                    tall(in: area.size)
                } else {
                    wide(in: area.size)
                }
            }
        }
        .background(Palette.window.ignoresSafeArea())
        .task {
            await load()
        }
    }

    private func wide(in size: CGSize) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                picture(corner: 7)
                    .frame(maxHeight: isActualSize ? nil : max(size.height - 94, 120))
                    .onTapGesture { isActualSize.toggle() }
                words
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(.top, 30)
                    .padding(.bottom, 80)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func tall(in size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 48) {
            picture(corner: 28)
                .frame(maxHeight: max(size.height - 40, 120))
            ScrollView {
                words
                    .padding(.top, 18)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 32)
        .padding(.top, 8)
    }

    @ViewBuilder private func picture(corner: CGFloat) -> some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Palette.chip
                    .aspectRatio(entry.picture?.aspect ?? 1.6, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Palette.line))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.title)
                .font(.system(size: 24, weight: .bold))
                .kerning(-0.6)
            TagChips(tags: entry.tags, picked: tag, pick: pick)
                .padding(.top, 14)
            HStack {
                Text("Text in this picture")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.gray)
                Spacer()
                if !text.isEmpty {
                    Button("Copy text") {
                        Clipboard.copy(text)
                        toast.show("Text copied")
                    }
                    .buttonStyle(.quiet)
                }
            }
            .padding(.top, 26)
            Text(text.isEmpty ? "No text was read from this picture." : text)
                .font(.system(size: 15))
                .lineSpacing(7)
                .foregroundStyle(text.isEmpty ? Palette.gray : Palette.body)
                .textSelection(.enabled)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        guard let id = entry.picture?.file else { return }
        file = try? await library.files(of: entry.id).first { $0.id == id }
        image = try? await library.thumbnail(of: id, maxSide: 2800)
        text = ((try? await library.text(of: id)) ?? [:]).sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
    }

    private func turnIntoNote() {
        guard let file, case .local(let url, _) = file.contents else { return }
        let name = "picture." + (UTType(file.type)?.preferredFilenameExtension ?? "png")
        let note = (["# \(entry.title)", "![](\(name))"] + (text.isEmpty ? [] : [text])).joined(separator: "\n\n")
        let picture = Attachment(name: name, type: file.type, contents: url)
        Task {
            do {
                let added = try await library.add(note, source: entry.item.source, tags: entry.item.tags, attaching: [picture])
                open(LibraryEntry(item: try await library.item(added.item), snippet: "", picture: nil))
                toast.show("Note made")
            } catch {
                toast.show("Could not make the note", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func copyImage() {
        if case .local(let url, _) = file?.contents, let whole = NSImage(contentsOf: url) {
            Clipboard.copy(whole)
        } else if let image {
            Clipboard.copy(NSImage(cgImage: image, size: .zero))
        } else {
            return
        }
        toast.show("Picture copied")
    }
}
