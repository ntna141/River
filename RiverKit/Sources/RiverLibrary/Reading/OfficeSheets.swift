import Foundation

struct OfficeSheets {
    private static let dates = Set(14...22).union(27...36).union(50...58)
    private static let day = 86_400.0

    private let file: OfficeFile
    private var words: [String] = []
    private var isDate: [Bool] = []
    private var start = Date(timeIntervalSince1970: -25_569 * day)

    init(in file: OfficeFile, workbook: String, links: [OfficeFile.Link]) {
        self.file = file
        file.read(workbook) { event in
            guard case .start("workbookPr", let attributes) = event else { return true }
            if ["1", "true"].contains(attributes["date1904"]) { start += 1462 * Self.day }
            return false
        }
        for link in links {
            switch link.kind {
            case "sharedStrings": words = Self.words(in: link.part, of: file)
            case "styles": isDate = Self.dateStyles(in: link.part, of: file)
            default: break
            }
        }
    }

    func text(of sheet: String, upTo limit: Int) -> String {
        var rows: [[Int: String]] = []
        var used = Set<Int>()
        var length = 0
        var row: [Int: String] = [:]
        var column = -1
        var cell: [String: String] = [:]
        var value = ""
        var isValue = false
        file.read(sheet, skipping: ["rPh", "f"]) { event in
            switch event {
            case .start("row", _):
                row = [:]
                column = -1
            case .start("c", let attributes):
                cell = attributes
                column = attributes["r"].flatMap(Self.column) ?? column + 1
                value = ""
            case .start("v", _), .start("t", _):
                isValue = true
            case .text(let text):
                if isValue { value += text }
            case .end("v"), .end("t"):
                isValue = false
            case .end("c"):
                let text = shown(value, cell).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !text.isEmpty else { return true }
                row[column] = text
                used.insert(column)
                length += text.count + 1
            case .end("row"):
                if !row.isEmpty { rows.append(row) }
            default:
                break
            }
            return length < limit
        }
        let columns = used.sorted()
        return rows.map { row in columns.map { row[$0] ?? "" }.joined(separator: "\t") }.joined(separator: "\n")
    }

    private func shown(_ value: String, _ cell: [String: String]) -> String {
        switch cell["t"] ?? "n" {
        case "s": return Int(value).flatMap { words.indices.contains($0) ? words[$0] : nil } ?? ""
        case "b": return value == "1" ? "TRUE" : "FALSE"
        case "e": return ""
        case "n":
            guard let number = Double(value) else { return value }
            if let style = cell["s"].flatMap(Int.init), isDate.indices.contains(style), isDate[style], (0..<2_958_466).contains(number) {
                return date(number)
            }
            return value.contains { ".eE".contains($0) } ? String(format: "%.15g", number) : value
        default: return value
        }
    }

    private func date(_ number: Double) -> String {
        let moment = (start + (number * Self.day).rounded()).formatted(.iso8601)
        let time = moment.dropFirst(11).prefix(5)
        if number < 1 { return String(time) }
        return moment.prefix(10) + (time == "00:00" ? "" : " \(time)")
    }

    private static func column(_ reference: String) -> Int? {
        var column = 0
        for letter in reference.uppercased().utf8 {
            guard (65...90).contains(letter), column < 1_000_000 else { break }
            column = column * 26 + Int(letter) - 64
        }
        return column > 0 ? column - 1 : nil
    }

    private static func words(in part: String, of file: OfficeFile) -> [String] {
        var words: [String] = []
        var word = ""
        var isText = false
        file.read(part, skipping: ["rPh"]) { event in
            switch event {
            case .start("si", _): word = ""
            case .start("t", _): isText = true
            case .text(let text): if isText { word += text }
            case .end("t"): isText = false
            case .end("si"): words.append(word)
            default: break
            }
            return true
        }
        return words
    }

    private static func dateStyles(in part: String, of file: OfficeFile) -> [Bool] {
        var formats: [Int: Bool] = [:]
        var styles: [Bool] = []
        var isCell = false
        file.read(part, skipping: ["dxfs"]) { event in
            switch event {
            case .start("numFmt", let attributes):
                if let id = attributes["numFmtId"].flatMap(Int.init), let code = attributes["formatCode"] { formats[id] = isDate(code) }
            case .start("cellXfs", _): isCell = true
            case .end("cellXfs"): isCell = false
            case .start("xf", let attributes):
                guard isCell else { return true }
                let id = attributes["numFmtId"].flatMap(Int.init) ?? 0
                styles.append(formats[id] ?? dates.contains(id))
            default: break
            }
            return true
        }
        return styles
    }

    private static func isDate(_ code: String) -> Bool {
        let code = code.lowercased()
        guard !code.contains(#/\[[hms]+\]/#) else { return false }
        return code.replacing(#/"[^"]*"|\[[^\]]*\]|[\\_*]./#, with: "").contains(#/[ymdhs]/#)
    }
}
