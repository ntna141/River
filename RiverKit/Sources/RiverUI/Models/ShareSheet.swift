#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class ShareSheet {
    #if os(macOS)
    fileprivate weak var anchor: NSView?
    public var willSave: (@MainActor () -> Void)?

    func present(_ items: [Any]) {
        guard let anchor, anchor.window != nil else { return }
        NSSharingServicePicker(items: items).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func export(_ files: ExportedFiles) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = files.name
        if let file = files.single, let type = UTType(filenameExtension: file.pathExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        let save: (NSApplication.ModalResponse) -> Void = { answer in
            defer { files.discard() }
            guard answer == .OK, let destination = panel.url else { return }
            do {
                try files.save(to: destination)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        if willSave == nil, let window = anchor?.window, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: save)
        } else {
            willSave?()
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: save)
        }
    }
    #else
    fileprivate weak var anchor: UIView?

    func present(_ items: [Any], then finish: (() -> Void)? = nil) {
        guard let anchor, var top = anchor.window?.rootViewController else {
            finish?()
            return
        }
        while let presented = top.presentedViewController {
            top = presented
        }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = anchor
        sheet.popoverPresentationController?.sourceRect = anchor.bounds
        sheet.completionWithItemsHandler = { activity, isDone, _, _ in
            if isDone || activity == nil {
                finish?()
            }
        }
        top.present(sheet, animated: true)
    }

    func export(_ files: ExportedFiles) {
        present(files.urls, then: files.discard)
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
