#if os(macOS)
import Foundation
import RiverLibrary

struct CLIPictures {
    private struct Link {
        let range: Range<String.Index>
        let path: String
    }

    let paths: [String]
    private let text: String
    private let links: [Link]

    init(in text: String) {
        self.text = text
        links = Self.links(in: text)
        var seen: Set<String> = []
        paths = links.map(\.path).filter { seen.insert($0).inserted }
    }

    func text(naming names: [String: String]) -> String {
        var result = text
        for link in links.reversed() {
            if let name = names[link.path] { result.replaceSubrange(link.range, with: NotePicture.address(of: name)) }
        }
        return result
    }

    static func file(at path: String) -> URL? {
        let plain = path.removingPercentEncoding ?? path
        let isAddress = path.lowercased().hasPrefix("file:")
        let places = isAddress ? [URL(string: path)?.path(percentEncoded: false)].compactMap { $0 } : [path, plain]
        return places.map { URL(filePath: ($0 as NSString).expandingTildeInPath) }.first {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isFolder) && !isFolder.boolValue
        }
    }

    private static func links(in text: String) -> [Link] {
        var links: [Link] = []
        var fence: Substring?
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let content = line.drop { $0 == " " || $0 == "\t" }
            let mark = content.prefix { $0 == content.first }
            let rest = content[mark.endIndex...]
            if let open = fence {
                if mark.hasPrefix(open), rest.allSatisfy(\.isWhitespace) { fence = nil }
                continue
            }
            if mark.hasPrefix("~~~") || (mark.hasPrefix("```") && !rest.contains("`")) {
                fence = mark
                continue
            }
            guard line.contains("![") else { continue }
            let pattern = #/(`+)(?:.*?[^`])\1(?!`)|!\[(?:\\.|[^\]\\])*\]\(\s*(?:<([^<>]*)>|((?:[^()]|\([^()]*\))*?))(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)/#
            for match in line.matches(of: pattern) {
                guard let place = match.2 ?? match.3, isLocal(place) else { continue }
                let isBracketed = match.2 != nil
                let start = isBracketed ? line.index(before: place.startIndex) : place.startIndex
                let end = isBracketed ? line.index(after: place.endIndex) : place.endIndex
                links.append(Link(range: start..<end, path: String(place)))
            }
        }
        return links
    }

    private static func isLocal(_ place: Substring) -> Bool {
        guard !place.isEmpty, !place.hasPrefix("//"), !place.hasPrefix("#") else { return false }
        return place.prefixMatch(of: #/[A-Za-z][A-Za-z0-9+.\-]*:/#) == nil || place.lowercased().hasPrefix("file:")
    }
}
#endif
