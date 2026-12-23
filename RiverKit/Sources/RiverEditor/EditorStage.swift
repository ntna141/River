#if os(macOS)
import AppKit
public typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformView = UIView
#endif
import SwiftUI

@MainActor
public final class EditorStage {
    weak var container: PlatformView?
    private var staged: EditorWebView?

    public init() {}

    public func attach(_ view: PlatformView) {
        guard container !== view else { return }
        container = view
        if let staged, staged.superview !== view {
            mount(staged, in: view)
        }
        EditorPool.shared.attach(self)
    }

    public func detach(_ view: PlatformView) {
        guard container === view else { return }
        container = nil
        EditorPool.shared.detach(self)
    }

    public func stage(_ webView: EditorWebView) {
        if let previous = staged, previous !== webView {
            EditorPool.shared.recycle(previous)
        }
        staged = webView
        guard let container else { return }
        if webView.superview !== container {
            mount(webView, in: container)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    public func holdSpare(_ webView: EditorWebView) {
        guard staged == nil, let container else { return }
        if webView.superview !== container {
            mount(webView, in: container)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    public func release(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        webView.removeFromSuperview()
    }

    public func discard(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        EditorPool.shared.recycle(webView)
    }

    private func mount(_ webView: EditorWebView, in container: PlatformView) {
        webView.frame = container.bounds
        #if os(macOS)
        webView.autoresizingMask = [.width, .height]
        #else
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        container.addSubview(webView)
    }
}

#if os(macOS)
public struct StageHost: NSViewRepresentable {
    public final class Container: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func layout() {
            super.layout()
            if bounds.width > 0, bounds.height > 0 {
                EditorPool.shared.warmIfNeeded()
            }
        }
    }

    public let stage: EditorStage

    public init(stage: EditorStage) {
        self.stage = stage
    }

    public func makeCoordinator() -> EditorStage {
        stage
    }

    public func makeNSView(context: Context) -> Container {
        let view = Container()
        view.wantsLayer = true
        stage.attach(view)
        return view
    }

    public func updateNSView(_ view: Container, context: Context) {
        stage.attach(view)
    }

    public static func dismantleNSView(_ view: Container, coordinator: EditorStage) {
        coordinator.detach(view)
        for subview in view.subviews {
            subview.removeFromSuperview()
        }
    }
}
#else
public struct StageHost: UIViewRepresentable {
    public final class Container: UIView {
        public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            nil
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.width > 0, bounds.height > 0 {
                EditorPool.shared.warmIfNeeded()
            }
        }
    }

    public let stage: EditorStage

    public init(stage: EditorStage) {
        self.stage = stage
    }

    public func makeCoordinator() -> EditorStage {
        stage
    }

    public func makeUIView(context: Context) -> Container {
        let view = Container()
        view.isUserInteractionEnabled = false
        stage.attach(view)
        return view
    }

    public func updateUIView(_ view: Container, context: Context) {
        stage.attach(view)
    }

    public static func dismantleUIView(_ view: Container, coordinator: EditorStage) {
        coordinator.detach(view)
        for subview in view.subviews {
            subview.removeFromSuperview()
        }
    }
}
#endif
