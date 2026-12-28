import AppKit
import RiverDesign
import SwiftUI
import WebKit

struct OnboardingCover<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
                .accessibilityHidden(true)
            OnboardingPanel(size: size) { content }
        }
        .background(KeyboardHold())
    }
}

struct OnboardingPanel<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: Content

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        GeometryReader { space in
            content
                .background(Palette.window)
                .clipShape(shape)
                .surface(shape, radius: 24, y: 10)
                .geometryGroup()
                .scaleEffect(fit(in: space.size))
                .frame(width: space.size.width, height: space.size.height)
        }
    }

    private func fit(in space: CGSize) -> CGFloat {
        max(min(1, (space.width - 32) / size.width, (space.height - 32) / size.height), 0.1)
    }
}

struct KeyboardHold: NSViewRepresentable {
    final class Holder: NSView {
        private var watch: NSKeyValueObservation?

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            watch = window.observe(\.firstResponder, options: .initial) { [weak self] _, _ in
                Task { @MainActor in self?.takeBack() }
            }
        }

        func stop() {
            watch = nil
        }

        private func takeBack() {
            guard watch != nil, let window else { return }
            let responder = window.firstResponder
            guard responder is NSText || responder is WKWebView else { return }
            window.makeFirstResponder(self)
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }

    func updateNSView(_ holder: Holder, context: Context) {}

    static func dismantleNSView(_ holder: Holder, coordinator: ()) {
        holder.stop()
    }
}
