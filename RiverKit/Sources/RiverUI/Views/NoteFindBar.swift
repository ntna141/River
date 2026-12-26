import RiverDesign
import RiverEditor
import SwiftUI

public struct NoteFindBar: View {
    private let controller: MarkdownEditor.Controller
    private let text: String
    private let isKey: Bool
    private let close: () -> Void
    @State private var query = MarkdownEditor.Controller.FindQuery()
    @State private var current = 0
    @State private var total = 0
    #if !os(macOS)
    @FocusState private var isTyping: Bool
    #endif

    public init(controller: MarkdownEditor.Controller, text: String, isKey: Bool = true, close: @escaping () -> Void) {
        self.controller = controller
        self.text = text
        self.isKey = isKey
        self.close = close
    }

    public var body: some View {
        bar
            .onChange(of: query) { find() }
            .onChange(of: text) {
                if !query.text.isEmpty { find(refresh: true) }
            }
    }

    @ViewBuilder private var count: some View {
        if !query.text.isEmpty {
            Text(total == 0 ? "No matches" : "\(current) of \(total)")
                .monospacedDigit()
                .fixedSize()
        }
    }

    private func find(step: Int = 0, refresh: Bool = false) {
        controller.find(query, step: step, refresh: refresh) { index, count in
            current = index
            total = count
        }
    }

    #if os(macOS)
    private var bar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                SearchTextField(
                    text: $query.text, placeholder: "Find in note",
                    onEscape: close, onStep: { find(step: $0) }
                )
                .frame(maxWidth: .infinity)
                HStack(spacing: 2) {
                    option("Aa", help: "Match Case", isOn: $query.matchCase)
                    option("ab", help: "Match Whole Word", isOn: $query.wholeWord, underline: true)
                }
                count
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Palette.chip, in: TagPill.shape)
            Group {
                Button("Previous match", systemImage: "chevron.up") { find(step: -1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g", modifiers: [.command, .shift]) : nil)
                    .help("Previous match (⇧⌘G)")
                Button("Next match", systemImage: "chevron.down") { find(step: 1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g") : nil)
                    .help("Next match (⌘G)")
            }
            .disabled(total == 0)
            .opacity(total == 0 ? 0.4 : 1)
            Button("Close Find", systemImage: "xmark", action: close)
                .help("Close Find (esc)")
        }
        .buttonStyle(.icon(isFilled: false, size: 24, font: .system(size: 12, weight: .medium), corner: 5))
        .font(.system(size: 12))
        .foregroundStyle(Palette.gray)
        .padding(.top, 8)
    }

    private func option(_ label: String, help: String, isOn: Binding<Bool>, underline: Bool = false) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .underline(underline)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? Palette.ink : Palette.gray)
                .frame(width: 24, height: 20)
                .background(isOn.wrappedValue ? Palette.hover : .clear, in: TagPill.shape)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
    #else
    private var bar: some View {
        HStack(spacing: Toolbar.gap) {
            HStack(spacing: Toolbar.itemSpacing) {
                options
                TextField("", text: $query.text, prompt: Text("Find in note").foregroundStyle(Palette.gray))
                    .plainTextInput()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.next)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.ink)
                    .focused($isTyping)
                    .frame(maxWidth: .infinity)
                    .frame(height: Toolbar.buttonSize)
                    .accessibilityLabel("Find in note")
                    .onSubmit {
                        find(step: 1)
                        isTyping = true
                    }
                count
                    .font(Toolbar.status)
                    .foregroundStyle(Palette.gray)
                    .padding(.trailing, 4)
                Group {
                    ToolButton(symbol: "chevron.up", help: "Previous match") { find(step: -1) }
                    ToolButton(symbol: "chevron.down", help: "Next match") { find(step: 1) }
                }
                .disabled(total == 0)
                .opacity(total == 0 ? 0.4 : 1)
            }
            .toolbarGroup()
            ToolButton(symbol: "xmark", help: "Close Find", action: close)
                .toolbarGroup()
        }
        .onAppear { isTyping = true }
    }

    private var options: some View {
        Menu {
            Toggle("Match Case", isOn: $query.matchCase)
            Toggle("Match Whole Word", isOn: $query.wholeWord)
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(Toolbar.symbol)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(query.matchCase || query.wholeWord ? Palette.ink : Palette.gray)
            .frame(width: Toolbar.buttonSize + 6, height: Toolbar.buttonSize)
            .contentShape(.rect)
        }
        .accessibilityLabel("Find options")
    }
    #endif
}
