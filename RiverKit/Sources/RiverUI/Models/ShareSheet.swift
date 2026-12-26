#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

@MainActor
public final class ShareSheet {
    #if os(macOS)
    fileprivate weak var anchor: NSView?

    func present(_ items: [Any]) {
        guard let anchor, anchor.window != nil else { return }
        NSSharingServicePicker(items: items).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
    #else
    fileprivate weak var anchor: UIView?

    func present(_ items: [Any]) {
        guard let anchor, var top = anchor.window?.rootViewController else { return }
        while let presented = top.presentedViewController {
            top = presented
        }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = anchor
        sheet.popoverPresentationController?.sourceRect = anchor.bounds
        top.present(sheet, animated: true)
    }
    #endif
}

#if os(macOS)
struct ShareAnchor: NSViewRepresentable {
    let sheet: ShareSheet

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        sheet.anchor = view
    }
}
#else
struct ShareAnchor: UIViewRepresentable {
    let sheet: ShareSheet

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        sheet.anchor = view
    }
}
#endif
