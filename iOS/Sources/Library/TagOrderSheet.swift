import RiverDesign
import RiverUI
import SwiftUI

struct TagOrderSheet: View {
    private static let margin: CGFloat = 24
    private static let gutter: CGFloat = 8
    private static let rowHeight: CGFloat = 48

    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var tags: [String]
    @State private var toast = Toast()

    init(model: LibraryModel) {
        self.model = model
        _tags = State(initialValue: model.userTags)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Reorder Tags", close: { dismiss() })
            List {
                ForEach(tags, id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                        .listRowInsets(EdgeInsets(top: 0, leading: Self.margin - Self.gutter, bottom: 0, trailing: 0))
                        .listRowBackground(Palette.raised)
                        .listRowSeparator(.hidden, edges: .top)
                        .listRowSeparator(tag == tags.last ? .hidden : .visible, edges: .bottom)
                        .listRowSeparatorTint(Palette.line)
                }
                .onMove(perform: move)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, Self.rowHeight)
            .environment(\.editMode, .constant(.active))
            .padding(.horizontal, Self.gutter)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            ToastPill(toast: toast)
                .padding(.bottom, 16)
        }
        .onChange(of: model.userTags) { _, next in
            if next.isEmpty {
                dismiss()
            } else if next != tags {
                tags = next
            }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard let from = source.first else { return }
        let tag = tags[from]
        var next = tags
        next.move(fromOffsets: source, toOffset: destination)
        guard next != tags, let place = next.firstIndex(of: tag) else { return }
        tags = next
        let previous = place > 0 ? next[place - 1] : nil
        let following = place < next.count - 1 ? next[place + 1] : nil
        Task {
            if await !model.moveTag(tag, after: previous, before: following) {
                tags = model.userTags
                toast.show("Could not move", symbol: "exclamationmark.triangle")
            }
        }
    }
}
