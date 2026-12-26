import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum FileText {
    static let maxLength = 10_000_000
    static let earlierLength = 500_000
    private static let partLength = 20_000

    static func read(_ file: URL, type: UTType) -> [Int: String]? {
        let pages: [String]
        if OfficeFile.canRead(type) {
            pages = OfficeFile(file)?.pages(upTo: maxLength) ?? []
        } else if BookFile.canRead(type) {
            pages = BookFile(file)?.pages(upTo: maxLength) ?? []
        } else if let document = document(type) {
            pages = [(try? NSAttributedString(url: file, options: [.documentType: document], documentAttributes: nil).string) ?? ""]
        } else if type.conforms(to: .text) {
            pages = [plain(file) ?? ""]
        } else {
            return nil
        }
        let hasOwnPages = type.conforms(to: .spreadsheet) || type.conforms(to: .presentation)
        let parts = hasOwnPages ? pages : pages.flatMap { parts(of: $0.prefix(maxLength)) }
        return Dictionary(uniqueKeysWithValues: parts.enumerated().map { ($0.offset, $0.element) })
            .filter { !$0.value.allSatisfy(\.isWhitespace) }
    }

    static func parts(of text: Substring) -> [String] {
        var parts: [String] = []
        var rest = text
        while let limit = rest.index(rest.startIndex, offsetBy: partLength, limitedBy: rest.endIndex), limit < rest.endIndex,
              let end = rest[..<limit].lastIndex(where: \.isNewline) ?? rest[limit...].firstIndex(where: \.isNewline) {
            parts.append(String(rest[..<end]))
            rest = rest[rest.index(after: end)...]
        }
        return parts + [String(rest)]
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
