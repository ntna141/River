import RiverCore
import RiverKit
import SwiftUI

struct LibraryCard: View {
    private static let cornerRadius: CGFloat = 14
    private static let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    let entry: LibraryEntry
    let isCompact: Bool
    let library: Library
    let query: String
    let activeTag: String?
    let isSelected: Bool
    let hasSelection: Bool
    let userTags: [String]
    let open: () -> Void
    let toggleSelect: () -> Void
    let pick: (String) -> Void
    let pin: () -> Void
    let delete: () -> Void
    let toggleTag: (String, Bool) -> Void
    let copyText: () -> Void
    let copyImage: () -> Void
    let copyLink: () -> Void

    @State private var image: CGImage?

    private var maxSide: Int {
        isCompact ? (entry.isTall ? 900 : 600) : 1200
    }

    private var inset: CGFloat {
        isCompact ? 14 : 18
    }

    private var titleFont: Font {
        .system(size: isCompact ? 14 : 16, weight: .semibold)
    }

    private var excerptFont: Font {
        .system(size: isCompact ? 13 : 15)
    }

    private var tagFont: Font {
        .system(size: isCompact ? 11 : 12, weight: .medium)
    }

    private var chipHeight: CGFloat {
        isCompact ? 20 : 22
    }

    private var fillsHeight: Bool {
        isCompact || entry.kind == .screen
    }

    private var showsCaption: Bool {
        entry.isSnippet && entry.excerpt.split { !$0.isLetter }.filter { $0.count >= 2 }.count >= 4
    }

    private var orderedTags: [String] {
        let topics = Set(entry.topics)
        let hasLeadingOrigin = entry.tags.first.map { !topics.contains($0) } ?? false
        if let activeTag, topics.contains(activeTag) {
            return TagNames.ordered(entry.tags, picked: activeTag, keepingLeading: hasLeadingOrigin)
        }
        return entry.tags
    }

    var body: some View {
        Button {
            if hasSelection {
                toggleSelect()
            } else {
                open()
            }
        } label: {
            cardBody
        }
        .buttonStyle(CardPressStyle())
        .contentShape(.contextMenuPreview, Self.shape)
        .contextMenu {
            contextMenuItems
        }
        .task(id: entry.picture.map { "\($0.file.rawValue)-\(maxSide)" }) {
            guard entry.kind == .screen, let file = entry.picture?.file else {
                image = nil
                return
            }
            if let cached = ImageCache.image(for: file, maxSide: maxSide) {
                image = cached
            } else {
                image = await ImageCache.load(file: file, maxSide: maxSide, from: library)
            }
        }
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch entry.kind {
            case .text:
                textContent
            case .screen:
                screenContent
            }
            if orderedTags.isEmpty {
                Color.clear
                    .frame(height: entry.kind == .text ? inset - 4 : 12)
            } else {
                tagFooter
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .background(Palette.card)
        .clipShape(Self.shape)
        .overlay(Self.shape.strokeBorder(isSelected ? Palette.ink : Palette.line, lineWidth: isSelected ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if entry.isPinned && !hasSelection {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .rotationEffect(.degrees(45))
                    .frame(width: 24, height: 24)
                    .background(Palette.raised, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.edge))
                    .offset(x: 6, y: -6)
            }
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.page)
                    .frame(width: 24, height: 24)
                    .background(Palette.ink, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.page, lineWidth: 2))
                    .offset(x: -6, y: -6)
            }
        }
    }

    private var textContent: some View {
        VStack(alignment: .leading, spacing: isCompact ? 7 : 8) {
            Text(entry.title)
                .font(titleFont)
                .kerning(-0.2)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !entry.excerpt.isEmpty {
                excerptText
                    .font(excerptFont)
                    .lineSpacing(4)
                    .lineLimit(isCompact ? nil : 4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: isCompact ? .infinity : nil, alignment: .topLeading)
            } else if isCompact {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, inset)
        .padding(.top, inset)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: isCompact ? .infinity : nil, alignment: .topLeading)
    }

    private var screenContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                Palette.chip
                if let loaded = image ?? entry.picture.flatMap({ ImageCache.image(for: $0.file, maxSide: maxSide) }) {
                    Color.clear
                        .overlay(alignment: .top) {
                            Image(decorative: loaded, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                        .clipped()
                }
                Palette.dim
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.line)
                    .frame(height: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(titleFont)
                    .kerning(-0.2)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if showsCaption {
                    excerptText
                        .font(.system(size: isCompact ? 12 : 13))
                        .lineSpacing(2.5)
                        .lineLimit(entry.isTall ? 4 : 2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, inset)
            .padding(.top, isCompact ? 10 : 12)
            .padding(.bottom, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var excerptText: Text {
        if query.allSatisfy(\.isWhitespace) {
            Text(entry.excerpt).foregroundStyle(Palette.gray)
        } else {
            Text(Highlight.text(entry.excerpt, query: query))
        }
    }

    @ViewBuilder private var tagFooter: some View {
        if isCompact {
            tagRow
                .fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .frame(height: chipHeight + 2)
                .clipped()
                .overlay(alignment: .trailing) {
                    LinearGradient(colors: [Palette.card.opacity(0), Palette.card], startPoint: .leading, endPoint: .trailing)
                        .frame(width: inset + 6)
                        .allowsHitTesting(false)
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                tagRow
            }
            .frame(height: chipHeight + 2)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: inset - 4)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: inset + 6)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    private var tagRow: some View {
        let topics = Set(entry.topics)
        return HStack(spacing: isCompact ? 6 : 8) {
            ForEach(orderedTags, id: \.self) { tag in
                let isTopic = topics.contains(tag)
                Button {
                    if hasSelection {
                        toggleSelect()
                    } else {
                        pick(tag)
                    }
                } label: {
                    Text(isTopic ? "#\(tag)" : tag)
                        .font(tagFont)
                        .foregroundStyle(isTopic ? Palette.body : Palette.gray)
                        .lineLimit(1)
                        .padding(.horizontal, isTopic ? 7 : 0)
                        .frame(height: chipHeight)
                        .background(isTopic ? Palette.chip : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, inset)
    }

    @ViewBuilder private var contextMenuItems: some View {
        if !userTags.isEmpty {
            Menu("Tag", systemImage: "number") {
                ForEach(userTags, id: \.self) { tag in
                    let hasTag = entry.topics.contains(tag)
                    Button {
                        toggleTag(tag, !hasTag)
                    } label: {
                        if hasTag {
                            Label("#\(tag)", systemImage: "checkmark")
                        } else {
                            Text("#\(tag)")
                        }
                    }
                }
            }
        }

        if entry.kind == .screen, entry.picture != nil {
            Button("Copy Image", systemImage: "photo", action: copyImage)
        }
        Button("Copy Text", systemImage: "square.on.square", action: copyText)
        if entry.link != nil {
            Button("Copy Link", systemImage: "link", action: copyLink)
        }

        Button(entry.isPinned ? "Unpin" : "Pin", systemImage: entry.isPinned ? "pin.slash" : "pin", action: pin)

        if let activeTag, userTags.contains(activeTag), entry.topics.contains(activeTag) {
            Button("Remove #\(activeTag)", systemImage: "xmark") {
                toggleTag(activeTag, false)
            }
        }

        Button(isSelected ? "Deselect" : "Select", systemImage: isSelected ? "checkmark.circle.fill" : "checkmark.circle", action: toggleSelect)

        Divider()

        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}

extension LibraryCard: Equatable {
    nonisolated static func == (lhs: LibraryCard, rhs: LibraryCard) -> Bool {
        lhs.entry == rhs.entry
            && lhs.isCompact == rhs.isCompact
            && lhs.query == rhs.query
            && lhs.activeTag == rhs.activeTag
            && lhs.isSelected == rhs.isSelected
            && lhs.hasSelection == rhs.hasSelection
            && lhs.userTags == rhs.userTags
    }
}

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
