import Foundation
package import PDFKit
package import UniformTypeIdentifiers
#if os(macOS)
import AppKit
private typealias PlatformFont = NSFont
#else
import UIKit
private typealias PlatformFont = UIFont
#endif

package struct FileText: Equatable, Sendable {
    package static let maxLength = 500_000

    package var title: String?
    package var pages: [Int: String] = [:]

    package init() {}

    package init(_ pdf: PDFDocument) throws {
        let name = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = name.isEmpty || Titled.isGenericTitle(name) ? nil : name
        var length = 0
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            let text = autoreleasepool { pdf.page(at: index)?.string ?? "" }
            guard !text.allSatisfy(\.isWhitespace) else { continue }
            pages[index] = text
            length += text.utf8.count
            if length >= Self.maxLength { break }
        }
    }

    package init(of file: URL, type: UTType) throws {
        self.init()
        if type.conforms(to: .pdf) {
            guard let pdf = PDFDocument(url: file) else { return }
            try self.init(pdf)
            return
        }
        let text = Self.rich(file, type: type) ?? (Self.isPlain(type) ? Self.plain(file) : nil) ?? ""
        guard !text.allSatisfy(\.isWhitespace) else { return }
        pages = [0: String(text.prefix(Self.maxLength))]
    }

    static func heading(of file: URL) -> String? {
        guard let pdf = PDFDocument(url: file), let page = pdf.page(at: 0)?.attributedString else { return nil }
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

    private static func isPlain(_ type: UTType) -> Bool {
        type.conforms(to: .text) && !type.conforms(to: .rtf)
    }

    private static func plain(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        var found: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &found, usedLossyConversion: nil)
        return encoding == 0 ? nil : found as String?
    }

    private static func rich(_ file: URL, type: UTType) -> String? {
        var kinds: [(UTType?, NSAttributedString.DocumentType)] = [(.rtf, .rtf)]
        #if os(macOS)
        kinds += [
            (UTType("org.openxmlformats.wordprocessingml.document"), .officeOpenXML), (UTType("com.microsoft.word.doc"), .docFormat),
            (UTType("org.oasis-open.opendocument.text"), .openDocument),
        ]
        #endif
        guard let kind = kinds.first(where: { $0.0.map(type.conforms(to:)) == true })?.1 else { return nil }
        return try? NSAttributedString(url: file, options: [.documentType: kind], documentAttributes: nil).string
    }
}
