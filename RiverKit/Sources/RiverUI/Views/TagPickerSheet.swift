#if os(iOS)
import RiverDesign
import SwiftUI

public struct TagPickerSheet: View {
    let tags: [String]
    let mark: (String) -> TagPickerMark
    let toggle: (String, Bool) -> Void
    let startsTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var isFinding: Bool

    public init(
        tags: [String],
        mark: @escaping (String) -> TagPickerMark,
        toggle: @escaping (String, Bool) -> Void,
        startsTyping: Bool = false
    ) {
        self.startsTyping = startsTyping
        self.tags = tags
        self.mark = mark
        self.toggle = toggle
    }

    public init(names: [String], available: [String], add: @escaping (String) -> Void, remove: @escaping (String) -> Void) {
        let known = Set(available)
        self.init(
            tags: available + names.filter { !known.contains($0) },
            mark: { names.contains($0) ? .all : .none },
            toggle: { tag, adding in adding ? add(tag) : remove(tag) }
        )
    }

    public var body: some View {
        let name = TagNames.draft(query)

        VStack(spacing: 0) {
            SheetHeader(title: "Tags", close: { dismiss() })

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(Toolbar.symbol)
                    .foregroundStyle(Palette.gray)
                    .accessibilityHidden(true)
                TextField("", text: $query, prompt: Text("Find or create tag").foregroundStyle(Palette.gray))
                    .plainTextInput()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.ink)
                    .focused($isFinding)
                    .onSubmit {
                        if !name.isEmpty { pick(name) }
                    }
                    .accessibilityLabel("Find or create tag")
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Palette.chip, in: Control.shape)
            .contentShape(Control.shape)
            .onTapGesture { isFinding = true }
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 8, trailing: 24))

            ScrollView {
                LazyVStack(spacing: 0) {
                    if name.isEmpty {
                        createRow("New tag") { isFinding = true }
                    }
                    ForEach(TagNames.matching(tags, for: query), id: \.self) { tag in
                        let state = mark(tag)
                        Button {
                            pick(tag)
                        } label: {
                            TagPickerRow {
                                Text("#\(tag)")
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 12)
                                switch state {
                                case .all:
                                    Image(systemName: "checkmark")
                                        .font(Control.symbol)
                                        .foregroundStyle(Palette.ink)
                                case .some:
                                    Image(systemName: "minus")
                                        .font(Control.symbol)
                                        .foregroundStyle(Palette.gray)
                                case .none:
                                    EmptyView()
                                }
                            }
                        }
                        .accessibilityAddTraits(state == .all ? .isSelected : [])
                        .accessibilityValue(state == .some ? "On some selected items" : "")
                    }
                    if !name.isEmpty, !tags.contains(name) {
                        createRow("Create #\(name)") { pick(name) }
                    }
                }
                .buttonStyle(TagPickerRowStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .task {
            if startsTyping { isFinding = true }
        }
    }

    private func createRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TagPickerRow {
                Label(title, systemImage: "plus")
                    .foregroundStyle(Palette.body)
            }
        }
    }

    private func pick(_ tag: String) {
        toggle(tag, mark(tag) != .all)
        query = ""
    }
}

private struct TagPickerRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            content
        }
        .font(.system(size: 15))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
        }
        .contentShape(.rect)
    }
}

private struct TagPickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
#endif
