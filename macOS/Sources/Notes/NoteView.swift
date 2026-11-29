import RiverKit
import RiverMacKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteView: View {
    private static let pictureSide = 2400

    let library: Library
    let id: Item.ID
    @State private var note: Result<Item, any Error>?
    @State private var picture: (file: FileID, image: CGImage)?
    @State private var pageText = ""
    @State private var blocks: [NoteBlock] = []
    @State private var files: [String: FileInfo] = [:]

    var body: some View {
        Group {
            switch note {
            case .success(let item): page(item)
            case .failure: ContentUnavailableView("This note is gone", systemImage: "trash")
            case nil: Color.clear
            }
        }
        .task {
            for await _ in await library.updates() {
                await load()
            }
        }
    }

    private func page(_ item: Item) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.title2.bold())
                    HStack(spacing: 6) {
                        if case .app(let name, _, _, _) = item.source {
                            Text(name)
                        }
                        if let link = item.link {
                            Link(link.host() ?? link.absoluteString, destination: link)
                        }
                        Text(item.createdAt, format: .dateTime.day().month().year().hour().minute())
                        Text("\(item.text.count + pageText.count) characters")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .padding(.bottom, 16)
                ForEach(blocks) { block in
                    NoteBlockView(library: library, block: block, files: files)
                }
                if !blocks.isEmpty {
                    Color.clear.frame(height: 16)
                }
                if let picture {
                    Image(decorative: picture.image, scale: 2)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                        .frame(maxWidth: .infinity, maxHeight: 400, alignment: .leading)
                        .padding(.bottom, 16)
                }
                if !pageText.isEmpty {
                    Text("From the page")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                    ForEach(Array(pageText.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { line in
                        Text(line.element)
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private func load() async {
        do {
            let item = try await library.item(id)
            let attached = try await library.files(of: id)
            if case .success(let shown) = note, shown.text == item.text {} else {
                blocks = await Self.blocks(of: item.text)
            }
            note = .success(item)
            files = Dictionary(attached.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            let file = attached.first { UTType($0.type)?.conforms(to: .image) == true }?.id
            if let file, file != picture?.file, let image = try await library.thumbnail(of: file, maxSide: Self.pictureSide) {
                picture = (file, image)
            }
            if let file {
                pageText = try await library.text(of: file).sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
            }
        } catch {
            note = .failure(error)
        }
    }

    @concurrent
    private static func blocks(of text: String) async -> [NoteBlock] {
        NoteBlock.blocks(of: text)
    }
}
