#if os(macOS)
import AppKit
#else
import ImageIO
import UIKit
#endif
import RiverDesign
import RiverImages
import RiverLibrary
import SwiftUI
import UniformTypeIdentifiers

public struct NoteBlockList: View {
    public let library: any NoteStore
    public let blocks: [NoteBlock]
    public let files: [String: FileInfo]

    public init(library: any NoteStore, blocks: [NoteBlock], files: [String: FileInfo]) {
        self.library = library
        self.blocks = blocks
        self.files = files
    }

    public var body: some View {
        ForEach(blocks) { block in
            NoteBlockView(library: library, block: block, files: files)
        }
    }
}

public struct NoteBlockView: View {
    public let library: any NoteStore
    public let block: NoteBlock
    public let files: [String: FileInfo]

    public init(library: any NoteStore, block: NoteBlock, files: [String: FileInfo]) {
        self.library = library
        self.block = block
        self.files = files
    }

    public var body: some View {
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
                .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 3) }
                .padding(.bottom, 8)
        case .item(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ItemMarker(marker: marker, depth: depth)
                Text(inline)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(depth) * ItemMarker.step)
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

    public nonisolated static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

private struct ItemMarker: View {
    #if os(macOS)
    static let step: CGFloat = 32
    #else
    static let step: CGFloat = 26
    #endif

    let marker: String
    let depth: Int

    var body: some View {
        if marker == "•" {
            // The hidden letter gives the drawn shape a text baseline to line up with.
            Text(verbatim: "x")
                .hidden()
                .overlay { shape.foregroundStyle(Palette.ink) }
                .frame(width: Self.step * 0.58, alignment: .leading)
                .padding(.leading, Self.step * 0.42)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Bullet")
        } else {
            Text(marker)
                .foregroundStyle(.secondary)
                .fixedSize()
                .padding(.trailing, 5)
                .frame(minWidth: Self.step, alignment: .trailing)
        }
    }

    @ViewBuilder private var shape: some View {
        switch depth % 3 {
        case 0: Circle().frame(width: 6.5, height: 6.5).offset(y: Self.drop)
        case 1: Circle().strokeBorder(lineWidth: 1.3).frame(width: 6.5, height: 6.5).offset(y: Self.drop)
        default: Rectangle().frame(width: 5.5, height: 5.5).offset(y: Self.drop)
        }
    }

    /// From the middle of the line down to the middle of a lowercase letter.
    private static let drop: CGFloat = 1.5
}

public struct CapturedTextPreview: View {
    private static let lines = PreparedCapture.previewLines
    private let text: AttributedString
    private let read: () -> Void
    @State private var isTruncated = false

    public init(text: AttributedString, read: @escaping () -> Void) {
        self.text = text
        self.read = read
    }

    private var content: some View {
        Text(text)
            .font(.system(size: 14))
            .lineSpacing(5)
            .foregroundStyle(Palette.body)
    }

    @ViewBuilder private var preview: some View {
        if isTruncated {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(perform: read)
        } else {
            content.textSelection(.enabled)
        }
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            preview
                .lineLimit(Self.lines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    content
                        .lineLimit(Self.lines + 1)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onPreferenceChange(Text.LayoutKey.self) { layouts in
                            isTruncated = layouts.contains { $0.layout.count > Self.lines }
                        }
                }
                .contextMenu {
                    Button("Open reader", systemImage: "text.alignleft", action: read)
                }
            if isTruncated {
                Button(action: read) {
                    HStack(spacing: 4) {
                        Text("Read more")
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.quiet)
            }
        }
    }
}

public struct CapturedNote: View {
    public static let column: CGFloat = 560

    public let library: any NoteStore
    public let blocks: [NoteBlock]
    public let files: [String: FileInfo]

    public init(library: any NoteStore, blocks: [NoteBlock], files: [String: FileInfo]) {
        self.library = library
        self.blocks = blocks
        self.files = files
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                NoteBlockList(library: library, blocks: blocks, files: files)
            }
            .frame(maxWidth: Self.column, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.automatic)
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
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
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

    let library: any NoteStore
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

#if os(macOS)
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
#else
private struct MovingImage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = Self.animatedImage(at: url)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        guard let size = uiView.image?.size, size.width > 0, size.height > 0 else { return nil }
        let scale = min((proposal.width ?? size.width) / size.width, (proposal.height ?? size.height) / size.height, 1)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func animatedImage(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return UIImage(contentsOfFile: url.path)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else {
            return CGImageSourceCreateImageAtIndex(source, 0, nil).map(UIImage.init(cgImage:))
        }
        var frames: [UIImage] = []
        var duration = 0.0
        for index in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: cgImage))
            duration += frameDuration(source, index: index)
        }
        return UIImage.animatedImage(with: frames, duration: max(duration, 0.1))
    }

    private static func frameDuration(_ source: CGImageSource, index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else { return 0.1 }
        let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double
        let delay = unclamped ?? clamped ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }
}
#endif
