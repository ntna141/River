import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum FileText {
    static let maxLength = 500_000

    static func read(_ file: URL, type: UTType) -> String? {
        let text: String?
        if let document = document(type) {
            text = try? NSAttributedString(url: file, options: [.documentType: document], documentAttributes: nil).string
        } else if type.conforms(to: .text) {
            text = plain(file)
        } else {
            return nil
        }
        guard let text, !text.allSatisfy(\.isWhitespace) else { return "" }
        return String(text.prefix(maxLength))
    }

    private static func plain(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        var found: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &found, usedLossyConversion: nil)
        return encoding == 0 ? nil : found as String?
    }

    private static func document(_ type: UTType) -> NSAttributedString.DocumentType? {
        var kinds: [(UTType?, NSAttributedString.DocumentType)] = [(.rtf, .rtf)]
        #if os(macOS)
        kinds += [
            (UTType("org.openxmlformats.wordprocessingml.document"), .officeOpenXML), (UTType("com.microsoft.word.doc"), .docFormat),
            (UTType("org.oasis-open.opendocument.text"), .openDocument),
        ]
        #endif
        return kinds.first { $0.0.map(type.conforms(to:)) == true }?.1
    }
}
