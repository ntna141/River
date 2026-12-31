import SwiftUI

public struct CloseButton: View {
    public let action: () -> Void
    public var isEscapeOn = true
    private let isFilled: Bool

    public init(action: @escaping () -> Void, isEscapeOn: Bool = true, isFilled: Bool = true) {
        self.action = action
        self.isEscapeOn = isEscapeOn
        self.isFilled = isFilled
    }

    public var body: some View {
        Button("Close", systemImage: "xmark", action: action)
            .buttonStyle(.icon(isFilled: isFilled))
            #if os(macOS)
            .keyboardShortcut(isEscapeOn ? .cancelAction : nil)
            .help("Close (esc)")
            #endif
    }
}

public struct SheetHeader: View {
    public let title: String
    public let close: (() -> Void)?
    public var isEscapeOn = true

    public init(title: String, close: (() -> Void)?, isEscapeOn: Bool = true) {
        self.title = title
        self.close = close
        self.isEscapeOn = isEscapeOn
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .kerning(-0.3)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 12)
            if let close {
                CloseButton(action: close, isEscapeOn: isEscapeOn)
            }
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24))
    }
}

public struct IconTile: View {
    public let symbol: String
    public let tint: Color

    public init(symbol: String, tint: Color) {
        self.symbol = symbol
        self.tint = tint
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: Control.height, height: Control.height)
            .background(tint.opacity(0.14), in: Control.shape)
            .accessibilityHidden(true)
    }
}

public struct SettingsRow<Accessory: View>: View {
    public static var symbolWidth: CGFloat { 20 }
    public static var symbolGap: CGFloat { 10 }

    public let title: String
    public let status: String?
    public let symbol: String
    @ViewBuilder public let control: () -> Accessory

    public init(_ title: String, status: String? = nil, symbol: String, @ViewBuilder control: @escaping () -> Accessory) {
        self.title = title
        self.status = status
        self.symbol = symbol
        self.control = control
    }

    public var body: some View {
        HStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(Palette.gray)
                .frame(width: Self.symbolWidth)
                .accessibilityHidden(true)
            Text(title)
                .font(Control.label)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.leading, Self.symbolGap)
            Spacer(minLength: 12)
            if let status {
                Text(status)
                    .font(Control.label)
                    .monospacedDigit()
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .padding(.trailing, 10)
                    .layoutPriority(1)
            }
            control()
                .layoutPriority(2)
        }
        .padding(.horizontal, SettingsGroup<EmptyView>.inset)
        .frame(minHeight: 44)
    }
}

public struct SettingsGroup<Content: View>: View {
    public static var inset: CGFloat { 12 }
    private static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private let title: String?
    private let note: String?
    private let content: Content

    public init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .padding(.leading, Self.inset)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle()
                                .fill(Palette.line)
                                .frame(height: 1)
                                .padding(.leading, Self.inset + SettingsRow<EmptyView>.symbolWidth + SettingsRow<EmptyView>.symbolGap)
                        }
                        row
                    }
                }
            }
            .background(Palette.well, in: Self.shape)
            if let note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.inset)
            }
        }
    }
}

public struct SettingsDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.vertical, 16)
    }
}

public struct DetailBar<Info: View, Actions: View>: View {
    public let close: () -> Void
    public var isEscapeOn = true
    public var isBackOn = true
    public var horizontalPadding: CGFloat = 32
    public var trailingPadding: CGFloat?
    @ViewBuilder public let info: Info
    @ViewBuilder public let actions: Actions

    public init(
        close: @escaping () -> Void,
        isEscapeOn: Bool = true,
        isBackOn: Bool = true,
        horizontalPadding: CGFloat = 32,
        trailingPadding: CGFloat? = nil,
        @ViewBuilder info: () -> Info,
        @ViewBuilder actions: () -> Actions
    ) {
        self.close = close
        self.isEscapeOn = isEscapeOn
        self.isBackOn = isBackOn
        self.horizontalPadding = horizontalPadding
        self.trailingPadding = trailingPadding
        self.info = info()
        self.actions = actions()
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button("Library", systemImage: "arrow.left", action: close)
                .buttonStyle(.soft)
                #if os(macOS)
                .keyboardShortcut(isEscapeOn ? .cancelAction : nil)
                .help("Back to the library (esc)")
                #endif
            info
                .font(.system(size: 12))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
                .padding(.leading, 5)
            Spacer(minLength: 12)
            actions
        }
        .padding(EdgeInsets(top: 16, leading: horizontalPadding, bottom: 12, trailing: trailingPadding ?? horizontalPadding))
        #if os(macOS)
        .background {
            Button("Back", action: close)
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!isBackOn)
                .opacity(0)
                .accessibilityHidden(true)
        }
        #endif
    }
}

public struct ConfirmDialog: View {
    public let title: String
    public let detail: String
    public let cancelTitle: String
    public let confirmTitle: String
    public let isDestructive: Bool
    public let cancel: () -> Void
    public let confirm: () -> Void
    @State private var isShown = false

    public init(
        title: String,
        detail: String,
        cancelTitle: String = "Cancel",
        confirmTitle: String,
        isDestructive: Bool = false,
        cancel: @escaping () -> Void,
        confirm: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.cancelTitle = cancelTitle
        self.confirmTitle = confirmTitle
        self.isDestructive = isDestructive
        self.cancel = cancel
        self.confirm = confirm
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .kerning(-0.2)
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.gray)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(cancelTitle, action: cancel)
                        .buttonStyle(.quiet)
                        #if os(macOS)
                        .keyboardShortcut(.cancelAction)
                        #endif
                    if isDestructive {
                        Button(confirmTitle, action: confirm)
                            .buttonStyle(.destructive)
                    } else {
                        Button(confirmTitle, action: confirm)
                            .buttonStyle(.raised)
                            #if os(macOS)
                            .keyboardShortcut(.defaultAction)
                            #endif
                    }
                }
            }
            .padding(20)
            .frame(width: 320)
            .surface(RoundedRectangle(cornerRadius: 14, style: .continuous), radius: 24, y: 10)
            .scaleEffect(isShown ? 1 : 0.96)
        }
        .onAppear {
            withAnimation(.bar) {
                isShown = true
            }
        }
    }
}

public struct TagDeleteDialog: View {
    private let tag: String
    private let cancel: () -> Void
    private let confirm: () -> Void

    public init(tag: String, cancel: @escaping () -> Void, confirm: @escaping () -> Void) {
        self.tag = tag
        self.cancel = cancel
        self.confirm = confirm
    }

    public var body: some View {
        ConfirmDialog(
            title: "Delete #\(tag)?",
            detail: "It comes off every item that has it. The items stay in your library. This cannot be undone.",
            confirmTitle: "Delete",
            isDestructive: true,
            cancel: cancel,
            confirm: confirm
        )
    }
}

public struct DeleteConfirmDialog: View {
    public let count: Int
    public let name: String
    public let cancel: () -> Void
    public let confirm: () -> Void

    public init(count: Int, name: String = "item", cancel: @escaping () -> Void, confirm: @escaping () -> Void) {
        self.count = count
        self.name = name
        self.cancel = cancel
        self.confirm = confirm
    }

    public var body: some View {
        ConfirmDialog(
            title: count == 1 ? "Delete \(name)?" : "Delete \(count) items?",
            detail: "You can restore \(count == 1 ? "it" : "them") for 30 days from Recently Deleted in Settings.",
            confirmTitle: "Delete",
            isDestructive: true,
            cancel: cancel,
            confirm: confirm
        )
    }
}
