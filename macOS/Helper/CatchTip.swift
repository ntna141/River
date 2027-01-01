import AppKit
import Observation
import RiverHelperLink
import SwiftUI

@MainActor
final class CatchTip {
    private static let size = CGSize(width: 1000, height: 180)

    private let state = TipState()
    private(set) var panel: NSPanel?
    private var moving: Task<Void, Never>?

    func show(_ tip: HelperTip?, hotKeys: [ShortcutAction: HotKey]) {
        moving?.cancel()
        guard let tip else {
            hide()
            return
        }
        state.hotKeys = hotKeys
        place()
        moving = Task {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            state.tip = tip
        }
    }

    private func hide() {
        state.tip = nil
        moving = Task {
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
            panel = nil
        }
    }

    private func place() {
        let screen = NSScreen.main ?? NSScreen.screens.first ?? NSScreen()
        let frame = NSRect(
            x: (screen.frame.midX - Self.size.width / 2).rounded(), y: screen.frame.maxY - Self.size.height,
            width: Self.size.width, height: Self.size.height
        )
        state.notch = CGSize(width: NotchGeometry.forScreen(screen).notchWidth, height: screen.safeAreaInsets.top)
        if let panel {
            panel.setFrame(frame, display: true)
        } else {
            panel = CatchOverlay.panel(frame, showing: CatchTipView(state: state))
        }
    }
}

@MainActor @Observable
final class TipState {
    var tip: HelperTip?
    var notch = CGSize.zero
    var hotKeys: [ShortcutAction: HotKey] = [:]

    subscript(action: ShortcutAction) -> HotKey {
        hotKeys[action] ?? action.fallback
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
                .stroke(Color(white: 0.56).opacity(state.tip == nil ? 0 : 1), lineWidth: 3)
                .padding(.top, -6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.78), value: state.tip)
    }

    private func row(_ tip: HelperTip) -> some View {
        HStack(spacing: 8) {
            words(tip)
        }
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 34)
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
        }
    }

    @ViewBuilder private var select: some View {
        if let (held, tapped, name) = state[.region].doubleTap {
            Text("Hold")
            key(held)
            Text("and tap \(name)")
            key(tapped)
            Text("twice (\(tapped)\(tapped))")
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
}
