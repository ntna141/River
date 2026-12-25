import PDFKit
import RiverDesign
public import SwiftUI
#if os(macOS)
import QuickLookUI
#else
import QuickLook
#endif

public struct FileView: View {
    private let file: OpenedFile
    private let match: FileMatch?

    public init(file: OpenedFile, match: FileMatch?) {
        self.file = file
        self.match = match
    }

    public var body: some View {
        if file.isPDF {
            PDFPages(url: file.url, match: match)
        } else {
            FilePreview(url: file.url)
        }
    }
}

private final class MatchedPDFView: PDFView {
    private var match: FileMatch?

    init(url: URL, match: FileMatch?) {
        super.init(frame: .zero)
        displayMode = .singlePageContinuous
        autoScales = true
        backgroundColor = .clear
        document = PDFDocument(url: url)
        self.match = match
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override func layout() {
        super.layout()
        showMatch()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        showMatch()
    }
    #endif

    private func showMatch() {
        guard let match, bounds.width > 0, bounds.height > 0 else { return }
        self.match = nil
        guard let page = document?.page(at: match.page) else { return }
        let found = SearchWords.ranges(of: match.query, in: page.string ?? "").compactMap(page.selection(for:))
        for selection in found {
            selection.color = .systemYellow.withAlphaComponent(0.45)
        }
        highlightedSelections = found
        DispatchQueue.main.async { [weak self] in
            self?.go(to: page)
            if let first = found.first {
                self?.go(to: first.bounds(for: page).insetBy(dx: 0, dy: -72), on: page)
            }
        }
    }
}

#if os(macOS)
private struct PDFPages: NSViewRepresentable {
    let url: URL
    let match: FileMatch?

    func makeNSView(context: Context) -> MatchedPDFView {
        MatchedPDFView(url: url, match: match)
    }

    func updateNSView(_ view: MatchedPDFView, context: Context) {}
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
#else
private struct PDFPages: UIViewRepresentable {
    let url: URL
    let match: FileMatch?

    func makeUIView(context: Context) -> MatchedPDFView {
        MatchedPDFView(url: url, match: match)
    }

    func updateUIView(_ view: MatchedPDFView, context: Context) {}
}

private struct FilePreview: UIViewControllerRepresentable {
    final class Source: NSObject, QLPreviewControllerDataSource {
        private let url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }

    let url: URL

    func makeCoordinator() -> Source {
        Source(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}
#endif
