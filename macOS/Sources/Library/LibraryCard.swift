import RiverKit
import SwiftUI

struct LibraryCard: View {
    let entry: LibraryEntry
    let library: Library
    let query: String
    let tag: String?
    let isLoading: Bool
    let open: () -> Void
    let pick: (String) -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch entry.kind {
                case .doc:
                    words
                    Spacer(minLength: 0)
                case .screen:
                    picture
                }
            }
            .opacity(isLoading ? 0.5 : 1)
            HStack(spacing: 10) {
                TagLine(tags: entry.tags, picked: tag, pick: pick)
                    .opacity(isLoading ? 0.5 : 1)
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 24)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 14))
        .background(Palette.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))
        .contentShape(.rect(cornerRadius: 14))
        .onTapGesture(perform: open)
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
        .allowsHitTesting(!isLoading)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.title)
                .font(.system(size: 14, weight: .semibold))
                .kerning(-0.14)
                .lineSpacing(1)
                .lineLimit(2)
            excerpt
                .font(.system(size: 13))
                .lineSpacing(4)
                .lineLimit(4)
        }
        .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
    }

    private var picture: some View {
        Color.clear
            .overlay(alignment: .topLeading) {
                if let file = entry.picture?.file {
                    Thumbnail(library: library, file: file, maxSide: entry.isTall ? 1200 : 900)
                }
            }
            .overlay(Palette.dim)
            .clipped()
            .overlay(alignment: .bottom) {
                if entry.isSnippet {
                    excerpt
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .lineLimit(2)
                        .padding(EdgeInsets(top: 9, leading: 20, bottom: 10, trailing: 20))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.card)
                }
            }
            .padding(.bottom, 16)
    }

    private var excerpt: Text {
        if query.split(whereSeparator: \.isWhitespace).contains(where: { $0.count > 1 }) {
            Text(Highlight.text(entry.excerpt, query: query))
        } else {
            Text(verbatim: entry.excerpt).foregroundStyle(Palette.gray)
        }
    }
}

struct Thumbnail: View {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 256 * 1024 * 1024
        return cache
    }()

    let library: Library
    let file: FileID
    let maxSide: Int
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image = image ?? Self.cache.object(forKey: key) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Palette.chip
            }
        }
        .task(id: key) {
            if let cached = Self.cache.object(forKey: key) {
                image = cached
            } else if let made = try? await library.thumbnail(of: file, maxSide: maxSide) {
                Self.cache.setObject(made, forKey: key, cost: made.bytesPerRow * made.height)
                image = made
            }
        }
    }

    private var key: NSString { "\(file.rawValue)-\(maxSide)" as NSString }
}

struct TagLine: View {
    let tags: [String]
    let picked: String?
    let pick: (String) -> Void

    var body: some View {
        FittingRow(spacing: 10) {
            ForEach(Array(tags.enumerated()), id: \.element) { place, tag in
                Button(place == 0 ? tag : "#\(tag)") { pick(tag) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tag == picked ? Palette.ink : Palette.gray)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

struct TagChips: View {
    let tags: [String]
    let picked: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Button(tag) { pick(tag) }
                    .buttonStyle(.chip(isOn: tag == picked))
            }
        }
    }
}

struct FittingRow: Layout {
    var spacing: CGFloat

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) -> CGSize {
        let natural = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: min(natural, proposal.width ?? natural), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) {
        var x = bounds.minX
        var fits = true
        for (subview, size) in zip(subviews, sizes) {
            fits = fits && x + size.width <= bounds.maxX + 0.5
            let point = fits ? CGPoint(x: x, y: bounds.midY) : CGPoint(x: bounds.maxX + 10_000, y: bounds.midY)
            subview.place(at: point, anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }
}

@MainActor
enum Highlight {
    static func text(_ text: String, query: String) -> AttributedString {
        var shown = AttributedString(text)
        shown.foregroundColor = Palette.gray
        for word in query.split(whereSeparator: \.isWhitespace) where word.count > 1 {
            var from = shown.startIndex
            while from < shown.endIndex, let found = shown[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                shown[found].foregroundColor = Palette.ink
                from = found.upperBound
            }
        }
        return shown
    }
}
