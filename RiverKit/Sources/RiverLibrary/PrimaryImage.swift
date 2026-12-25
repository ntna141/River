import UniformTypeIdentifiers

extension Array {
    package func primaryImageIndex(for kind: Item.Kind?, _ metadata: (Element) -> (name: String, type: String)) -> Int? {
        if kind == .file { return firstIndex { metadata($0).name == FileImport.coverName } }
        var first: Int?
        var named: Int?
        for (index, element) in enumerated() {
            let (name, type) = metadata(element)
            guard UTType(type)?.conforms(to: .image) == true else { continue }
            if kind == .link, name.hasPrefix("preview.") { return index }
            if first == nil { first = index }
            if named == nil, name.wholeMatch(of: #/image-\d+\..+/#) == nil {
                if kind != .link { return index }
                named = index
            }
        }
        return named ?? first
    }
}

extension Array where Element == FileInfo {
    public func primaryImage(for kind: Item.Kind?) -> FileInfo? {
        guard let index = primaryImageIndex(for: kind, { ($0.name, $0.type) }) else { return nil }
        return self[index]
    }
}
