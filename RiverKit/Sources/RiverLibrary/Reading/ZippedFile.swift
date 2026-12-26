import Foundation
import ZIPFoundation

struct ZippedFile {
    private static let largestPart = 64_000_000

    private let archive: Archive
    private let entries: [String: Entry]

    init?(_ file: URL) {
        guard let archive = try? Archive(url: file, accessMode: .read, pathEncoding: nil) else { return nil }
        self.archive = archive
        entries = Dictionary(archive.map { ($0.path.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    func contents(of part: String) -> Data? {
        guard let entry = entries[part.lowercased()] else { return nil }
        var data = Data()
        _ = try? archive.extract(entry, skipCRC32: true) { piece in
            data += piece
            if data.count >= Self.largestPart { throw CancellationError() }
        }
        return data
    }

    func read(_ part: String, skipping skipped: Set<String> = [], handle: (XMLEvent) -> Bool) {
        guard let data = contents(of: part) else { return }
        XMLEvents.read(data, skipping: skipped, handle: handle)
    }

    static func path(to target: String, from part: String) -> String {
        var path = target.hasPrefix("/") ? [] : part.split(separator: "/").dropLast().map(String.init)
        for step in (target.removingPercentEncoding ?? target).split(separator: "/") where step != "." {
            if step == ".." { _ = path.popLast() } else { path.append(String(step)) }
        }
        return path.joined(separator: "/")
    }
}
