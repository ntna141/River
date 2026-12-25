import Foundation
import UniformTypeIdentifiers

enum ReadableFile {
    private static let narrowest = 40
    private static let code: [UTType] = [.sourceCode, .json, .xml, .html, .yaml, .log, .commaSeparatedText, .tabSeparatedText]

    static func text(_ pages: [String], type: UTType) -> String {
        if type.conforms(to: .pdf) {
            return pages.map(paragraphs).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        let text = pages.joined(separator: "\n")
        guard code.contains(where: type.conforms(to:)), !text.contains("```") else { return text }
        return "```\n\(text.trimmingCharacters(in: .newlines))\n```"
    }

    static func paragraphs(_ page: String) -> String {
        let lines = page.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let lengths = lines.map(\.count).filter { $0 > 0 }.sorted()
        guard !lengths.isEmpty else { return "" }
        let width = lengths[lengths.count * 4 / 5]
        let isShort = { (line: String) in line.count < width * 7 / 10 }
        var paragraphs: [String] = []
        var current = ""
        var last = ""
        for line in lines {
            let isNew = current.isEmpty || line.isEmpty || width < narrowest || isShort(last)
                || line.prefixMatch(of: /[-•*]\s|\d+[.)]\s/) != nil
                || (isShort(line) && last.last.map { ".!?:".contains($0) } == true && line.first?.isLowercase == false)
            if isNew {
                if !current.isEmpty { paragraphs.append(current) }
                current = line
            } else if current.hasSuffix("-"), current.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                current = current.dropLast() + line
            } else {
                current += " " + line
            }
            last = line
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }
}
