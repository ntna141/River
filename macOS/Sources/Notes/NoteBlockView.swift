import AppKit
import RiverKit
import RiverMacKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteBlockList: View {
    let library: Library
    let blocks: [NoteBlock]
    let files: [String: FileInfo]

    var body: some View {
        ForEach(blocks) { block in
            NoteBlockView(library: library, block: block, files: files)
        }
    }
}

struct NoteBlockView: View {
    let library: Library
    let block: NoteBlock
    let files: [String: FileInfo]

    var body: some View {
        switch block.kind {
        case .heading(let level):
            Text(inline)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .textSelection(.enabled)
                .padding(.top, 10)
                .padding(.bottom, 4)
        case .paragraph:
            Text(inline)
                .textSelection(.enabled)
                .padding(.bottom, 8)
        case .quote:
            Text(inline)
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 3) }
                .padding(.bottom, 8)
        case .item(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .foregroundStyle(.secondary)
                Text(inline)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(depth) * 16)
            .padding(.bottom, 4)
        case .code:
            Text(block.text)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: .rect(cornerRadius: 6))
                .padding(.bottom, 8)
        case .image(let name):
            if let file = files[name] {
                NoteImage(library: library, file: file)
                    .padding(.bottom, 8)
            } else if let link = URL(string: name), link.scheme?.hasPrefix("http") == true {
                Link(block.text.isEmpty ? name : block.text, destination: link)
                    .padding(.bottom, 8)
            }
        case .rule:
            Divider()
                .padding(.vertical, 8)
        case .table(let table):
            NoteTableView(table: table)
                .padding(.bottom, 10)
        }
    }

    private var inline: AttributedString {
        Self.inline(block.text)
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

private struct NoteTableView: View {
    let table: NoteTable

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { col, text in
                        cell(text, alignment: alignment(for: col), isHeader: true, isLastColumn: col == table.headers.count - 1)
                    }
                }
                .background(Palette.chip)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { col, text in
                            cell(text, alignment: alignment(for: col), isHeader: false, isLastColumn: col == row.count - 1)
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
        }
    }

    private func cell(_ text: String, alignment: HorizontalAlignment, isHeader: Bool, isLastColumn: Bool) -> some View {
        Text(NoteBlockView.inline(text))
            .font(.system(size: 13, weight: isHeader ? .semibold : .regular))
            .foregroundStyle(isHeader ? Palette.ink : Palette.body)
            .multilineTextAlignment(textAlignment(for: alignment))
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
            .overlay(alignment: .trailing) {
                if !isLastColumn {
                    Palette.line.frame(width: 1)
                }
            }
    }

    private func alignment(for column: Int) -> HorizontalAlignment {
        guard table.alignments.indices.contains(column) else { return .leading }
        return switch table.alignments[column] {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func textAlignment(for alignment: HorizontalAlignment) -> TextAlignment {
        switch alignment {
        case .center: .center
        case .trailing: .trailing
        default: .leading
        }
    }
}

private struct NoteImage: View {
    private static let maxSide = 1600

    let library: Library
    let file: FileInfo
    @State private var image: CGImage?

    var body: some View {
        Group {
            if UTType(file.type)?.conforms(to: .gif) == true, case .local(let url, _) = file.contents {
                MovingImage(url: url)
            } else if let image = image ?? ImageCache.image(for: file.id, maxSide: Self.maxSide) {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear.frame(height: 120)
            }
        }
        .frame(maxWidth: 640, maxHeight: 480, alignment: .leading)
        .task(id: file.id) {
            image = await ImageCache.load(file: file.id, maxSide: Self.maxSide, from: library)
        }
    }
}

private struct MovingImage: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(contentsOf: url)
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        guard let size = nsView.image?.size, size.width > 0, size.height > 0 else { return nil }
        let scale = min((proposal.width ?? size.width) / size.width, (proposal.height ?? size.height) / size.height, 1)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
