import Foundation
import PDFKit
#if os(macOS)
import AppKit
private typealias PlatformFont = NSFont
#else
import UIKit
private typealias PlatformFont = UIFont
#endif

enum PDFTitle {
    static func written(in pdf: PDFDocument) -> String? {
        let title = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty || Titled.isGenericTitle(title) ? nil : title
    }

    static func heading(of pdf: PDFDocument) -> String? {
        guard let page = pdf.page(at: 0)?.attributedString else { return nil }
        let whole = page.string as NSString
        var lines: [(size: CGFloat, range: NSRange)] = []
        page.enumerateAttribute(.font, in: NSRange(location: 0, length: page.length)) { font, range, _ in
            let size = (font as? PlatformFont)?.pointSize ?? 0
            if let last = lines.last, abs(last.size - size) < 1 || whole.substring(with: range).allSatisfy(\.isWhitespace) {
                lines[lines.count - 1].range = NSUnionRange(last.range, range)
            } else {
                lines.append((size, range))
            }
        }
        let headings = lines.compactMap { line -> (size: CGFloat, text: String, isWhole: Bool)? in
            let text = whole.substring(with: line.range).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard text.count >= 8, !text.hasPrefix("arXiv:") else { return nil }
            let before = whole.substring(to: line.range.location).last, after = whole.substring(from: NSMaxRange(line.range)).first
            let isWhole = before?.isNewline != false && (whole.substring(with: line.range).last?.isNewline == true || after?.isNewline != false)
            return (line.size, text, isWhole)
        }
        guard let best = headings.max(by: { $0.size < $1.size }), best.isWhole, best.text.count <= 200, best.text.contains(" "),
              headings.count(where: { $0.size > best.size - 1 }) == 1
        else { return nil }
        return best.text
    }
}
