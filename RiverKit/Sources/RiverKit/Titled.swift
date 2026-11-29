public struct Titled: Equatable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    public init(_ text: String) {
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = lines.first, first == "#" || first.hasPrefix("# ") else {
            self.init(title: "", body: text)
            return
        }
        let rest = lines.count > 1 ? lines[1] : ""
        self.init(title: String(first.dropFirst(2)), body: String(rest.hasPrefix("\n") ? rest.dropFirst() : rest))
    }

    public var text: String {
        let line = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        if line.isEmpty, Titled(body) == Titled(title: "", body: body) {
            return body
        }
        return body.isEmpty ? "# \(line)" : "# \(line)\n\n\(body)"
    }
}
