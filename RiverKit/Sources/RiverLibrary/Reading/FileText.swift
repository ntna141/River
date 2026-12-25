import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum FileText {
    static let maxLength = 500_000

    static func read(_ file: URL, type: UTType) -> [Int: String]? {
        let pages: [String]
        if OfficeFile.canRead(type) {
            pages = OfficeFile(file)?.pages(upTo: maxLength) ?? []
        } else if let document = document(type) {
            pages = [(try? NSAttributedString(url: file, options: [.documentType: document], documentAttributes: nil).string) ?? ""]
        } else if type.conforms(to: .text) {
            pages = [plain(file) ?? ""]
        } else {
            return nil
        }
        return Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($0.offset, String($0.element.prefix(maxLength))) })
            .filter { !$0.value.allSatisfy(\.isWhitespace) }
    }

    private static func plain(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        var found: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &found, usedLossyConversion: nil)
        return encoding == 0 ? nil : found as String?
    }

    private static func document(_ type: UTType) -> NSAttributedString.DocumentType? {
        if type.conforms(to: .rtf) { return .rtf }
        #if os(macOS)
        if let word = UTType("com.microsoft.word.doc"), type.conforms(to: word) { return .docFormat }
        if let open = UTType("org.oasis-open.opendocument.text"), type.conforms(to: open) { return .openDocument }
        #endif
        return nil
    }
}
