import Foundation
import libxml2

struct BookProse {
    private static let skipped: Set<String> = ["head", "script", "style", "svg", "rt", "rp"]
    private static let blocks: Set<String> = [
        "address", "article", "aside", "blockquote", "body", "caption", "dd", "div", "dl", "dt", "figcaption", "figure", "footer",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li", "main", "ol", "p", "pre", "section", "table", "tr", "ul",
    ]

    private var lines: [String] = []
    private var line = ""
    private var isListed = false
    private var isExact = false

    static func text(of page: Data) -> String {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        let document = page.withUnsafeBytes {
            htmlReadMemory($0.baseAddress?.assumingMemoryBound(to: CChar.self), Int32($0.count), nil, encoding(of: page), Int32(options))
        }
        guard let document else { return "" }
        defer { xmlFreeDoc(document) }
        var prose = BookProse()
        prose.take(xmlDocGetRootElement(document))
        prose.endLine()
        return prose.lines.joined(separator: "\n")
    }

    private static func encoding(of page: Data) -> String? {
        if page.starts(with: [0xFF, 0xFE]) || page.starts(with: [0xFE, 0xFF]) { return "UTF-16" }
        return String(data: page, encoding: .utf8) == nil ? nil : "UTF-8"
    }

    private mutating func take(_ first: xmlNodePtr?) {
        var next = first
        while let node = next {
            next = node.pointee.next
            switch node.pointee.type {
            case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
                if let text = node.pointee.content { add(String(cString: text)) }
            case XML_ELEMENT_NODE:
                enter(String(cString: node.pointee.name).lowercased(), node.pointee.children)
            default: break
            }
        }
    }

    private mutating func enter(_ name: String, _ children: xmlNodePtr?) {
        guard !Self.skipped.contains(name) else { return }
        let isBlock = Self.blocks.contains(name)
        let wasExact = isExact
        if isBlock || name == "br" { endLine() }
        if name == "li" { isListed = true }
        if name == "pre" { isExact = true }
        take(children)
        if name == "td" || name == "th" { line += "\t" }
        if isBlock { endLine() }
        isExact = wasExact
        if name == "li" { isListed = false }
    }

    private mutating func add(_ text: String) {
        guard !isExact else { return line += text }
        for character in text {
            if !character.isWhitespace {
                line.append(character)
            } else if line.last?.isWhitespace == false {
                line.append(" ")
            }
        }
    }

    private mutating func endLine() {
        let text = line.trimmingCharacters(in: isExact ? .newlines : .whitespacesAndNewlines)
        line = ""
        guard !text.allSatisfy(\.isWhitespace) else { return }
        lines.append(isListed ? "- \(text)" : text)
        isListed = false
    }
}
