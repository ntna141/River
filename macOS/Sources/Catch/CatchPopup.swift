import AppKit
import Observation
import SwiftUI

@MainActor
final class CatchPopup {
    private static let size = CGSize(width: 160, height: 70)

    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(below anchor: NSRect) {
        hiding?.cancel()
        panel?.orderOut(nil)

        let state = PopupState()
        let panel = NSPanel(
            contentRect: frame(below: anchor), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CatchPopupView(state: state))
        panel.orderFrontRegardless()
        self.panel = panel

        hiding = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            state.shown = false
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func frame(below anchor: NSRect) -> NSRect {
        var origin = CGPoint(x: anchor.midX - Self.size.width / 2, y: anchor.minY - Self.size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - Self.size.width - 8)
        }
        return NSRect(origin: origin, size: Self.size)
    }
}

@MainActor @Observable
private final class PopupState {
    var shown = false
}

private struct CatchPopupView: View {
    let state: PopupState

    var body: some View {
        Label("Caught", systemImage: "checkmark")
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .scaleEffect(state.shown ? 1 : 0.1, anchor: .top)
            .opacity(state.shown ? 1 : 0)
            .animation(.spring(duration: 0.4, bounce: 0.3), value: state.shown)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear { state.shown = true }
    }
}
