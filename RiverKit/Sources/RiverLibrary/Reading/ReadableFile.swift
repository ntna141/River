import Foundation
import UniformTypeIdentifiers

enum ReadableFile {
    private static let narrowest = 40
    private static let mostCells = 1000
    private static let longest = 500_000
    private static let code: [UTType] = [.sourceCode, .json, .xml, .html, .yaml, .log, .commaSeparatedText, .tabSeparatedText]

    static func text(_ whole: [String], type: UTType) -> String {
        var pages: [String] = []
        var left = longest
        for page in whole where left > 0 {
            pages.append(String(page.prefix(left)))
            left -= pages[pages.count - 1].count
        }
        if type.conforms(to: .pdf) {
            return pages.map(paragraphs).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        let isSheet = type.conforms(to: .spreadsheet)
        let text = pages.joined(separator: isSheet ? "\n\n" : type.conforms(to: .presentation) ? "\n\n---\n\n" : "\n")
        if OfficeFile.canRead(type), text.count(where: { $0 == "\t" }) <= mostCells { return tables(text) }
        guard isSheet || code.contains(where: type.conforms(to:)), !text.contains("```") else { return text }
        return "```\n\(text.trimmingCharacters(in: .newlines))\n```"
    }

    static func tables(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let width = { (line: Substring) in line.count(where: { $0 == "\t" }) }
        var result: [String] = []
        var index = 0
        while index < lines.count {
            let columns = width(lines[index])
            let end = lines[index...].firstIndex { width($0) != columns } ?? lines.count
            if columns > 0, end - index > 1 {
                let rows = lines[index..<end].map { line in
                    let cells = line.replacing("|", with: "\\|").split(separator: "\t", omittingEmptySubsequences: false)
                    return "| \(cells.joined(separator: " | ")) |"
                }
                let rule = "|" + String(repeating: " --- |", count: columns + 1)
                result += [""] + [rows[0], rule] + rows.dropFirst() + [""]
            } else {
                result += lines[index..<end].map(String.init)
            }
            index = end
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .newlines)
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
