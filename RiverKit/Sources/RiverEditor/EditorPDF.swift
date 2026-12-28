import CoreGraphics
import Foundation
import WebKit

public enum PaperSize: Sendable {
    case letter, a4

    public static var local: PaperSize {
        Locale.current.measurementSystem == .us ? .letter : .a4
    }

    var size: CGSize {
        switch self {
        case .letter: CGSize(width: 612, height: 792)
        case .a4: CGSize(width: 595, height: 842)
        }
    }
}

@MainActor
public enum EditorPDF {
    public enum Failure: Error {
        case notLoaded, notDrawn
    }

    private struct Link {
        let url: URL
        let frame: CGRect
    }

    private static let scale = 0.75
    private static let margin = 54.0
    private static let patience = Duration.seconds(20)

    public static func make(_ note: EditorNote, on paper: PaperSize = .local) async throws -> Data {
        let size = paper.size
        let view = EditorWebView()
        defer { view.teardown() }
        view.messages.target = EditorPool.shared
        view.navigationDelegate = EditorPool.shared
        view.frame = CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale)
        #if os(macOS)
        view.appearance = NSAppearance(named: .aqua)
        #else
        view.overrideUserInterfaceStyle = .light
        view.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        try await open(note, in: view)

        let answer = try await view.callAsyncJavaScript(
            "return await river.paginate(height)", arguments: ["height": (size.height - 2 * margin) / scale], in: nil, contentWorld: .page
        )
        guard let answer = answer as? [String: Any], let starts = answer["starts"] as? [Double], let bottom = answer["bottom"] as? Double
        else { throw Failure.notDrawn }
        let links = (answer["links"] as? [[String: Any]] ?? []).compactMap(link)

        let made = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let details = [kCGPDFContextTitle: note.title] as CFDictionary
        guard let consumer = CGDataConsumer(data: made), let context = CGContext(consumer: consumer, mediaBox: &box, details)
        else { throw Failure.notDrawn }
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : max(bottom, start + 1)
            let slice = CGRect(x: 0, y: start, width: size.width / scale, height: end - start)
            let configuration = WKPDFConfiguration()
            configuration.rect = slice
            let data = try await view.pdf(configuration: configuration)
            guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1)
            else { throw Failure.notDrawn }
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: 0, y: size.height - margin - slice.height * scale)
            context.scaleBy(x: scale, y: scale)
            context.clip(to: CGRect(origin: .zero, size: slice.size))
            context.drawPDFPage(page)
            context.restoreGState()
            for link in links where link.frame.midY >= start && link.frame.midY < end {
                context.setURL(link.url as CFURL, for: CGRect(
                    x: link.frame.minX * scale, y: size.height - margin - (link.frame.maxY - start) * scale,
                    width: link.frame.width * scale, height: link.frame.height * scale
                ))
            }
            context.endPDFPage()
        }
        context.closePDF()
        return made as Data
    }

    private static func open(_ note: EditorNote, in view: EditorWebView) async throws {
        let opening = Task {
            view.load(URLRequest(url: EditorFiles.page))
            await view.waitUntilReady()
            guard !Task.isCancelled else { return }
            await view.load(
                images: note.images, cover: note.cover, title: note.title, text: note.text, bottomInset: 0, loadImage: note.loadImage
            )
        }
        let limit = Task {
            try await Task.sleep(for: patience)
            opening.cancel()
        }
        await opening.value
        limit.cancel()
        guard view.loaded != nil else { throw Failure.notLoaded }
    }

    private static func link(_ found: [String: Any]) -> Link? {
        guard let address = found["url"] as? String, let url = URL(string: address),
              let x = found["x"] as? Double, let y = found["y"] as? Double,
              let width = found["width"] as? Double, let height = found["height"] as? Double
        else { return nil }
        return Link(url: url, frame: CGRect(x: x, y: y, width: width, height: height))
    }
}
