import Foundation

struct OfficeProse {
    private static let repeated: Set<String> = ["dt", "ftr", "hdr", "sldNum", "sldImg"]

    private var lines: [String] = []
    private var length = 0
    private var line = ""
    private var rows: [[String]] = []
    private var cells: [String] = []
    private var isText = false
    private var isListed = false
    private var isRepeated = false
    private var isSettingTabs = false

    static func text(of part: String, in file: ZippedFile, upTo limit: Int) -> String {
        var prose = OfficeProse()
        file.read(part, skipping: ["Fallback", "moveFrom", "pPrChange", "fld"]) { event in
            prose.take(event)
            return prose.length < limit
        }
        return prose.lines.joined(separator: "\n")
    }

    private mutating func take(_ event: XMLEvent) {
        switch event {
        case .text(let text):
            if isText, !isRepeated { line += text }
        case .start(let name, let attributes):
            switch name {
            case "p": endLine()
            case "t": isText = true
            case "tabs": isSettingTabs = true
            case "tab": if !isSettingTabs { line += "\t" }
            case "br", "cr": line += "\n"
            case "noBreakHyphen": line += "-"
            case "numId": isListed = attributes.first { $0.key.hasSuffix("val") }?.value != "0"
            case "ph": isRepeated = attributes["type"].map(Self.repeated.contains) ?? false
            case "tr": rows.append([])
            case "tc": cells.append("")
            default: break
            }
        case .end(let name):
            switch name {
            case "p": endLine()
            case "t": isText = false
            case "tabs": isSettingTabs = false
            case "sp": isRepeated = false
            case "tc": if let cell = cells.popLast(), !rows.isEmpty { rows[rows.count - 1].append(cell) }
            case "tr": if let row = rows.popLast(), row.contains(where: { !$0.isEmpty }) { add(row.joined(separator: "\t")) }
            default: break
            }
        }
    }

    private mutating func endLine() {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { add(isListed && cells.isEmpty ? "- \(text)" : text) }
        line = ""
        isListed = false
    }

    private mutating func add(_ text: String) {
        length += text.count
        guard let cell = cells.last else { return lines.append(text) }
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        cells[cells.count - 1] = cell.isEmpty ? words : "\(cell) \(words)"
    }
}
