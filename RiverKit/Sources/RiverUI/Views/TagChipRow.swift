#if os(iOS)
import RiverDesign
import SwiftUI

public struct TagChipRow: View {
    public let tags: [String]
    public let title: String
    public let collapsesTitle: Bool
    public let add: () -> Void
    public let remove: (String) -> Void
    public let pick: ((String) -> Void)?

    public init(
        tags: [String],
        title: String = "Tags",
        collapsesTitle: Bool = false,
        add: @escaping () -> Void,
        remove: @escaping (String) -> Void,
        pick: ((String) -> Void)? = nil
    ) {
        self.tags = tags
        self.title = title
        self.collapsesTitle = collapsesTitle
        self.add = add
        self.remove = remove
        self.pick = pick
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button(action: add) {
                Label(title, systemImage: "plus")
                    .labelStyle(AdderLabelStyle(showsTitle: !collapsesTitle || tags.isEmpty))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.body)
                    .frame(minWidth: 32, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add tag")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        chip(tag)
                    }
                }
            }
            .animation(.easeOut(duration: 0.15), value: tags)
        }
        .frame(height: 44)
    }

    private func chip(_ tag: String) -> some View {
        HStack(spacing: 0) {
            if let pick {
                Button { pick(tag) } label: { name(tag) }
            } else {
                name(tag)
            }
            Button { remove(tag) } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.gray)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Remove \(tag)")
        }
        .buttonStyle(.plain)
        .font(.subheadline)
        .foregroundStyle(Palette.body)
        .background {
            Control.shape.fill(Palette.chip).padding(.vertical, 6)
        }
    }

    private func name(_ tag: String) -> some View {
        Text("#\(tag)")
            .lineLimit(1)
            .padding(.leading, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
    }
}

private struct AdderLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if showsTitle {
                configuration.title
            }
        }
    }
}
#endif
