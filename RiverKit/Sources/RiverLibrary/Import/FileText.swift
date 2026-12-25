import Foundation
package import PDFKit
package import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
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
