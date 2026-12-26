public struct NotchSearch: Equatable {
    private struct Step: Equatable {
        let entry: LibraryEntry
        let request: LibraryModel.Request
    }

    public private(set) var request: LibraryModel.Request
    private var trail: [Step] = []

    public init(limit: Int) {
        request = LibraryModel.Request(limit: limit)
    }

    public var query: String {
        get { request.query }
        set { request.query = newValue }
    }

    public var picked: String? {
        request.tag ?? request.origin
    }

    public var isNarrowed: Bool {
        request.isSearch || picked != nil
    }

    public var canGoBack: Bool {
        !query.isEmpty || picked != nil || !trail.isEmpty
    }

    public mutating func toggle(_ name: String, isTag: Bool) {
        narrow(to: name == picked ? nil : name, isTag: isTag)
    }

    public mutating func pick(_ name: String, isTag: Bool, from entry: LibraryEntry?) {
        if let entry {
            trail.append(Step(entry: entry, request: request))
        }
        query = ""
        narrow(to: name, isTag: isTag)
    }

    public mutating func goBack() -> LibraryEntry? {
        if !query.isEmpty {
            query = ""
            return nil
        }
        if let step = trail.popLast() {
            request = step.request
            return step.entry
        }
        narrow(to: nil, isTag: false)
        return nil
    }

    public mutating func forgetTrail() {
        trail = []
    }

    private mutating func narrow(to name: String?, isTag: Bool) {
        request.tag = isTag ? name : nil
        request.origin = isTag ? nil : name
    }
}
