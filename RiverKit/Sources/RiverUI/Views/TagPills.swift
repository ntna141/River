import RiverDesign
import SwiftUI

public struct PillTooltip: Equatable, @unchecked Sendable {
    public let label: String
    public let anchor: Anchor<CGRect>

    public init(label: String, anchor: Anchor<CGRect>) {
        self.label = label
        self.anchor = anchor
    }

    public static func == (lhs: PillTooltip, rhs: PillTooltip) -> Bool {
        lhs.label == rhs.label
    }
}

public struct PillTooltipKey: SwiftUI.PreferenceKey {
    public static var defaultValue: PillTooltip? { nil }

    public static func reduce(value: inout PillTooltip?, nextValue: () -> PillTooltip?) {
        if let next = nextValue() {
            value = next
        }
    }
}

public struct PillIconButton: View {
    public let symbol: String
    public let label: String
    public var isActive = false
    public var isEnabled = true
    public var showTooltip = true
    public var onHoverChange: ((Bool) -> Void)? = nil
    public let action: () -> Void
    @State private var isHovered = false

    public init(
        symbol: String,
        label: String,
        isActive: Bool = false,
        isEnabled: Bool = true,
        showTooltip: Bool = true,
        onHoverChange: ((Bool) -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.label = label
        self.isActive = isActive
        self.isEnabled = isEnabled
        self.showTooltip = showTooltip
        self.onHoverChange = onHoverChange
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(
                    isEnabled
                        ? (isActive || isHovered ? Palette.ink : Palette.gray)
                        : Palette.gray.opacity(0.45)
                )
                .frame(width: 22, height: 20)
                .background(isEnabled && isHovered ? Palette.hover : .clear, in: Control.chip)
                .contentShape(Control.chip)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            isHovered = hovering
            onHoverChange?(hovering)
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .anchorPreference(key: PillTooltipKey.self, value: .bounds) { anchor in
            showTooltip && isHovered ? PillTooltip(label: label, anchor: anchor) : nil
        }
        .accessibilityLabel(label)
    }
}

public struct TagDraftPill: View {
    public let initial: String
    public var minWidth: CGFloat = 24
    public let accessibilityLabel: String
    public var continuesOnSubmit: Bool = false
    public let commit: (String) -> Void
    public let cancel: () -> Void

    @State private var draft = ""
    @State private var isHoveringPill = false
    #if os(macOS)
    @State private var focusToken = 0
    @State private var clicks = ClickAway()
    #else
    @FocusState private var isEditing: Bool
    #endif

    public init(
        initial: String,
        minWidth: CGFloat = 24,
        accessibilityLabel: String,
        continuesOnSubmit: Bool = false,
        commit: @escaping (String) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.initial = initial
        self.minWidth = minWidth
        self.accessibilityLabel = accessibilityLabel
        self.continuesOnSubmit = continuesOnSubmit
        self.commit = commit
        self.cancel = cancel
    }

    private var normalisedDraft: String {
        TagNames.draft(draft)
    }

    public var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                Text("#")
                    .font(Control.strong)
                    .foregroundStyle(Palette.gray)
                ZStack(alignment: .leading) {
                    Text(draft.isEmpty ? " " : draft)
                        .font(Control.strong)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.trailing, 4)
                        .opacity(0)
                        .accessibilityHidden(true)
                    #if os(macOS)
                    MacTagTextField(
                        text: $draft,
                        focusToken: focusToken,
                        fontSize: 13,
                        fontWeight: .semibold,
                        accessibilityLabel: accessibilityLabel,
                        onSubmit: submit,
                        onCancel: cancelDraft
                    )
                    #else
                    TextField("", text: $draft)
                        .plainTextInput()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .font(Control.strong)
                        .foregroundStyle(Palette.ink)
                        .focused($isEditing)
                        .accessibilityLabel(accessibilityLabel)
                        .onSubmit(submit)
                    #endif
                }
                .frame(minWidth: minWidth, maxWidth: 180, alignment: .leading)
            }
            .padding(.leading, 11)
            .padding(.trailing, 4)
            .frame(height: Control.height)

            Rectangle()
                .fill(Palette.faint)
                .frame(width: 1, height: 12)

            HStack(spacing: 2) {
                PillIconButton(
                    symbol: "checkmark",
                    label: "Save",
                    isActive: !normalisedDraft.isEmpty,
                    isEnabled: !normalisedDraft.isEmpty,
                    showTooltip: false,
                    action: acceptAndClose
                )
                PillIconButton(symbol: "xmark", label: "Cancel", showTooltip: false, action: cancelDraft)
            }
            .padding(.trailing, 4)
        }
        .frame(height: Control.height)
        .background(Palette.chip, in: Control.shape)
        .onHover { isHoveringPill = $0 }
        .onAppear {
            draft = initial
            #if os(macOS)
            focusToken += 1
            clicks.start {
                if !isHoveringPill {
                    acceptAndClose()
                }
            }
            #else
            Task { isEditing = true }
            #endif
        }
        #if os(macOS)
        .onDisappear(perform: clicks.stop)
        #endif
    }

    private func submit() {
        let next = normalisedDraft
        if next.isEmpty || next == initial {
            cancelDraft()
            return
        }
        if continuesOnSubmit {
            draft = ""
            commit(next)
            #if os(macOS)
            focusToken += 1
            #else
            Task { isEditing = true }
            #endif
        } else {
            acceptAndClose()
        }
    }

    private func acceptAndClose() {
        #if os(macOS)
        clicks.stop()
        #else
        isEditing = false
        #endif
        let next = normalisedDraft
        draft = ""
        if next.isEmpty || next == initial {
            cancel()
        } else {
            commit(next)
            if continuesOnSubmit {
                cancel()
            }
        }
    }

    private func cancelDraft() {
        #if os(macOS)
        clicks.stop()
        #else
        isEditing = false
        #endif
        draft = initial
        cancel()
    }
}

public struct TagLine: View {
    public let tags: [String]
    public let picked: String?
    public let pick: (String) -> Void

    public init(tags: [String], picked: String?, pick: @escaping (String) -> Void) {
        self.tags = tags
        self.picked = picked
        self.pick = pick
    }

    public var body: some View {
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
