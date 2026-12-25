#if os(macOS)
import AppKit
import PDFKit
import QuickLookUI
public import SwiftUI

public struct FileView: View {
    private let file: OpenedFile
    private let page: Int?

    public init(file: OpenedFile, page: Int?) {
        self.file = file
        self.page = page
    }

    public var body: some View {
        if file.isPDF {
            PDFPages(url: file.url, page: page)
        } else {
            FilePreview(url: file.url)
        }
    }
}

private struct PDFPages: NSViewRepresentable {
    let url: URL
    let page: Int?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        if let page, let shown = view.document?.page(at: page) {
            DispatchQueue.main.async {
                view.go(to: shown)
            }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

private struct FilePreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
#endif
