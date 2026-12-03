import RiverCore
import RiverKit
import SwiftUI

struct LibraryCard: View {
    private static let cornerRadius: CGFloat = 14
    private static let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    let entry: LibraryEntry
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
        entry.isTall ? 900 : 600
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
            tagFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    .padding(8)
            }
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.page)
                    .frame(width: 22, height: 22)
                    .background(Palette.ink, in: Circle())
                    .padding(8)
            }
        }
    }

    private var textContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(entry.title)
                .font(.system(size: 14, weight: .semibold))
                .kerning(-0.14)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !entry.excerpt.isEmpty {
                Text(Highlight.text(entry.excerpt, query: query))
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    .font(.system(size: 13.5, weight: .semibold))
                    .kerning(-0.14)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if showsCaption {
                    Text(Highlight.text(entry.excerpt, query: query))
                        .font(.system(size: 12))
                        .lineSpacing(2.5)
                        .lineLimit(entry.isTall ? 4 : 2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var tagFooter: some View {
        let topics = Set(entry.topics)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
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
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isTopic ? Palette.body : Palette.gray)
                            .lineLimit(1)
                            .padding(.horizontal, isTopic ? 6 : 0)
                            .frame(height: 20)
                            .background(isTopic ? Palette.chip : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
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

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
