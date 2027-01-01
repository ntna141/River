import AppKit
import Observation
import RiverHelperLink
import SwiftUI

@MainActor
final class CatchTip {
    private static let size = CGSize(width: 820, height: 180)

    private let state: TipState
    private(set) var panel: NSPanel?
    private var moving: Task<Void, Never>?

    init(send: @escaping @MainActor (HelperEvent) -> Void) {
        state = TipState(send: send)
    }

    func show(_ tip: HelperTip?, hotKeys: [ShortcutAction: HotKey]) {
        moving?.cancel()
        guard let tip else {
            hide()
            return
        }
        state.hotKeys = hotKeys
        let panel = placed()
        panel.ignoresMouseEvents = !tip.hasButtons
        moving = Task {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            state.tip = tip
        }
    }

    private func hide() {
        state.tip = nil
        panel?.ignoresMouseEvents = true
        moving = Task {
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
            panel = nil
        }
    }

    private func placed() -> NSPanel {
        let screen = NSScreen.main ?? NSScreen.screens.first ?? NSScreen()
        let frame = NSRect(
            x: (screen.frame.midX - Self.size.width / 2).rounded(), y: screen.frame.maxY - Self.size.height,
            width: Self.size.width, height: Self.size.height
        )
        state.notch = CGSize(width: NotchGeometry.forScreen(screen).notchWidth, height: screen.safeAreaInsets.top)
        if let panel {
            panel.setFrame(frame, display: true)
            return panel
        }
        let made = CatchOverlay.panel(frame, showing: CatchTipView(state: state))
        panel = made
        return made
    }
}

@MainActor @Observable
final class TipState {
    var tip: HelperTip?
    var notch = CGSize.zero
    var hotKeys: [ShortcutAction: HotKey] = [:]
    @ObservationIgnored let send: @MainActor (HelperEvent) -> Void

    init(send: @escaping @MainActor (HelperEvent) -> Void) {
        self.send = send
    }

    subscript(action: ShortcutAction) -> HotKey {
        hotKeys[action] ?? action.fallback
    }
}

extension HelperTip {
    fileprivate var hasBack: Bool {
        self == .open || self == .edit
    }

    fileprivate var next: String? {
        switch self {
        case .edit: "Next"
        case .made: "Continue"
        default: nil
        }
    }

    fileprivate var hasButtons: Bool {
        hasBack || next != nil
    }
}

struct CatchTipView: View {
    let state: TipState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous)

    var body: some View {
        ZStack(alignment: .bottom) {
            if let tip = state.tip {
                row(tip)
                    .id(tip)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: state.notch.width + (state.tip == nil ? 0 : 48))
        .padding(.top, state.notch.height)
        .background(.black)
        .clipShape(Self.shape)
        .overlay {
            Self.shape
                .stroke(.white.opacity(state.tip == nil ? 0 : 0.14))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.78), value: state.tip)
    }

    private func row(_ tip: HelperTip) -> some View {
        HStack(spacing: 8) {
            if tip.hasBack {
                button("Back", isQuiet: true) { state.send(.tipBack) }
                    .padding(.trailing, 9)
            }
            words(tip)
            if let next = tip.next {
                button(next, isQuiet: false) { state.send(.tipNext) }
                    .padding(.leading, 9)
            }
        }
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, tip.hasBack ? 24 : 34)
        .padding(.trailing, tip.next == nil ? 34 : 24)
        .frame(height: 92)
    }

    @ViewBuilder private func words(_ tip: HelperTip) -> some View {
        switch tip {
        case .capture:
            Text("Press")
            key(state[.capture].label)
            Text("to capture this page")
        case .select:
            select
            Text("then drag over some text")
        case .selectAgain:
            Text("No text there.")
            select
            Text("to try again")
        case .open: Text("Open your screenshot")
        case .write: Text("Write a note")
        case .expand: Text("Open it full page")
        case .edit: Text("This is your note on a full page. Type something")
        case .readText: Text("See the text")
        case .makeNote: Text("Turn the text found on the website into a note")
        case .made: Text("The text from the website is now its own note you can edit")
        }
    }

    @ViewBuilder private var select: some View {
        if let (held, tapped) = state[.region].doubleTap {
            Text("Hold")
            key(held)
            Text("and tap")
            key(tapped)
        } else {
            Text("Press")
            key(state[.region].label)
        }
    }

    private func key(_ symbols: String) -> some View {
        Text(symbols)
            .padding(.horizontal, 8)
            .frame(minWidth: 32)
            .frame(height: 32)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func button(_ title: String, isQuiet: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isQuiet ? .white.opacity(0.6) : .black)
                .padding(.horizontal, isQuiet ? 6 : 13)
                .frame(height: 34)
                .background(.white.opacity(isQuiet ? 0 : 1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
