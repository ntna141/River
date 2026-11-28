import RiverKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteView: View {
    private static let pictureSide = 2400

    let library: Library
    let id: Item.ID
    @State private var note: Result<Item, any Error>?
    @State private var picture: (file: FileID, image: CGImage)?
    @State private var pageText = ""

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
                lines(of: item.text, in: "note")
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
                    lines(of: pageText, in: "page")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private struct Line: Identifiable {
        let id: String
        let text: Substring
    }

    @ViewBuilder
    private func lines(of text: String, in part: String) -> some View {
        if !text.isEmpty {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map {
                Line(id: "\(part) \($0.offset)", text: $0.element)
            }
            ForEach(lines) { line in
                Text(line.text)
                    .textSelection(.enabled)
            }
            Color.clear.frame(height: 16)
        }
    }

    private func load() async {
        do {
            note = .success(try await library.item(id))
            let file = try await library.files(of: id).first { UTType($0.type)?.conforms(to: .image) == true }?.id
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
}
