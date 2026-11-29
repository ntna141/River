import AppKit
import Observation
import SwiftUI

@MainActor
final class CatchPopup {
    enum Message {
        case caught
        case pageNotRead
        case modelNotReady

        var size: CGSize {
            switch self {
            case .caught: CGSize(width: 220, height: 90)
            case .pageNotRead, .modelNotReady: CGSize(width: 560, height: 90)
            }
        }

        var seconds: Double {
            switch self {
            case .caught: 1.6
            case .pageNotRead, .modelNotReady: 4
            }
        }
    }

    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(over window: CGRect, _ message: Message = .caught) {
        hiding?.cancel()
        panel?.orderOut(nil)

        let state = PopupState()
        let panel = CatchOverlay.panel(frame(over: window, size: message.size), showing: CatchPopupView(state: state, message: message))
        self.panel = panel

        hiding = Task {
            try? await Task.sleep(for: .seconds(message.seconds))
            guard !Task.isCancelled else { return }
            state.shown = false
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func frame(over window: CGRect, size: CGSize) -> NSRect {
        let caught = CatchOverlay.rect(of: window)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: caught.midX, y: caught.midY)) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else {
            return NSRect(x: caught.midX - size.width / 2, y: caught.minY + 6, width: size.width, height: size.height)
        }
        return NSRect(x: area.midX - size.width / 2, y: area.minY, width: size.width, height: size.height)
    }
}

@MainActor @Observable
private final class PopupState {
    var shown = false
}

private struct CatchPopupView: View {
    let state: PopupState
    let message: CatchPopup.Message

    var body: some View {
        Group {
            switch message {
            case .caught:
                pill(symbol: "checkmark", title: "Captured")
            case .pageNotRead:
                pill(symbol: "exclamationmark.triangle", title: "Page not read", hint: "Stay on the window until the frame fades.")
            case .modelNotReady:
                pill(symbol: "exclamationmark.triangle", title: "Not captured", hint: "River is still getting ready. Try again in a moment.")
            }
        }
        .scaleEffect(state.shown ? 1 : 0.92, anchor: .bottom)
        .opacity(state.shown ? 1 : 0)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: state.shown)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onAppear { state.shown = true }
    }

    private func pill(symbol: String, title: String, hint: String? = nil) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(Control.symbol)
                .foregroundStyle(Palette.ink)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
            if let hint {
                Text(hint)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.gray)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .floating()
    }
}
