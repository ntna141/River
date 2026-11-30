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
        }
    }

    private var inline: AttributedString {
        (try? AttributedString(markdown: block.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(block.text)
    }
}

private struct NoteImage: View {
    let library: Library
    let file: FileInfo
    @State private var image: CGImage?

    var body: some View {
        Group {
            if UTType(file.type)?.conforms(to: .gif) == true, case .local(let url, _) = file.contents {
                MovingImage(url: url)
            } else if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear.frame(height: 120)
            }
        }
        .frame(maxWidth: 640, maxHeight: 480, alignment: .leading)
        .task {
            image = try? await library.thumbnail(of: file.id, maxSide: 1600)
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
